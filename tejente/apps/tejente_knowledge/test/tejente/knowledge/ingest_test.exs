defmodule Tejente.Knowledge.IngestTest do
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Ingest.Application.{Ingest, RunImports, Segments}
  alias Tejente.Knowledge.Search.Application.{Explore, GetClaim, Search}
  alias Tejente.Knowledge.Shared.Application.ReviewQueue
  alias Tejente.Knowledge.Shared.Domain.TargetKind
  alias Tejente.Knowledge.Test.InMemory.{Fetcher, OMap, ScriptedLlm}

  @wool "Ventilated facade insulation uses 8 cm mineral wool in zone B."
  @doc_text Enum.join(
              [
                "# Facades",
                "Ventilated facade insulation uses 8 cm mineral wool in zone B. The client asked for a darker colour.",
                "",
                "# Roofs",
                "Flat roof waterproofing uses EPDM membranes on every project."
              ],
              "\n"
            )

  defp file(text, name \\ "quality-report.txt"),
    do: %{content: text, name: name, media_type: "text/plain"}

  # Areas: projects keeps .txt files for one year.
  defp keep_areas do
    Enum.map(areas(), fn
      %{id: "projects"} = a ->
        %{
          a
          | policy: %{
              a.policy
              | retention: [%{file_type: "txt", keep: "P1Y", visibility: "internal"}]
            }
        }

      a ->
        a
    end)
  end

  defp world, do: Tejente.Knowledge.Test.Fixture.setup(areas: keep_areas())

  # The model answers extraction with `by_section[title]`, verification with `supported` and
  # the phrasings with `phrasings` (a map text → questions, ADR-039).
  defp model(w, by_section, supported \\ fn _ -> true end, phrasings \\ %{}) do
    ScriptedLlm.respond(w.env, fn req ->
      cond do
        String.starts_with?(req.system, "For each item") ->
          verdicts(req.prompt, supported)

        String.starts_with?(req.system, "You write the questions") ->
          questions(req.prompt, phrasings)

        true ->
          extraction(req.prompt, by_section)
      end
    end)
  end

  defp questions(prompt, phrasings) do
    entries = prompt |> String.split("\n") |> Enum.flat_map(&asked(&1, phrasings))
    %{"questions" => entries}
  end

  defp asked(line, phrasings) do
    case String.split(line, ": ", parts: 2) do
      [id, text] -> for q <- Map.get(phrasings, text, []), do: %{"id" => id, "question" => q}
      _ -> []
    end
  end

  defp search(w, actor, cmd), do: {:ok, _} = Search.run(w.d, actor, cmd)

  # Two failed searches and one explore leave the use with a predicted gap for the question.
  defp predicted_gap(w, question) do
    for who <- ["pedro", "marta"], do: search(w, who, %{question: question})

    {:ok, %{items: items}} = Explore.run(w.d, "ana", %{mode: :likely_gaps})
    Enum.find_value(items, fn item -> if item.question == question, do: item.gap_id end)
  end

  defp verdicts(prompt, supported) do
    results =
      ~r/\[(\d+)\] statement: (.*)/
      |> Regex.scan(prompt)
      |> Enum.map(fn [_, i, text] ->
        %{"index" => String.to_integer(i), "supported" => supported.(text)}
      end)

    %{"results" => results}
  end

  defp extraction(prompt, by_section) do
    title =
      case Regex.run(~r/^# (.*)$/m, prompt) do
        [_, t] -> t
        nil -> ""
      end

    case Map.get(by_section, title, []) do
      {:error, message} -> raise message
      claims -> %{"claims" => claims}
    end
  end

  defp claimish(text, excerpt), do: %{"text" => text, "excerpt" => excerpt}

  defp ingest(w, actor, cmd) do
    {:ok, r} = Ingest.run(w.d, actor, Map.put(cmd, :request_id, req()))
    r
  end

  defp run_imports(w) do
    {:ok, r} = RunImports.run(w.d)
    r
  end

  defp imported(w, job),
    do: db(w).claims |> OMap.values() |> Enum.filter(&(&1.import && &1.import.job == job))

  defp job(w, id), do: OMap.get(db(w).imports, id)
  defp llm_calls(w), do: ScriptedLlm.calls(w.env)

  defp decide(w, actor, cmd) do
    {:ok, r} = Decide.run(w.d, actor, Map.put(cmd, :request_id, req()))
    r
  end

  describe "ingest: once (ADR-015)" do
    test "IN1 extracts, drops hallucinations, and queues everything for review even in open areas" do
      w = world()

      model(w, %{
        "Facades" => [
          claimish(
            "Facades in zone B use 8 cm mineral wool.",
            "uses 8 cm mineral wool in zone B"
          ),
          # not in the document
          claimish("Facades are painted red.", "painted red")
        ],
        "Roofs" => [
          claimish(
            "Flat roofs use EPDM membranes.",
            "Flat roof waterproofing uses EPDM membranes"
          )
        ]
      })

      r =
        ingest(w, "marta", %{
          area: "projects",
          source: %{location: "drive://q.txt", file: file(@doc_text)}
        })

      assert %{status: :queued, job_id: job_id} = r
      # nothing happens until the background run
      assert llm_calls(w) == []

      assert run_imports(w) == %{finished: [job_id], failed: [], pending: []}
      # ADR-048: the cost of a background import is charged to whoever asked for it.
      assert Enum.all?(ScriptedLlm.scopes(w.env), &(&1.caller.actor == "marta"))
      # AI7: and every call says which import it belongs to.
      assert Enum.all?(ScriptedLlm.scopes(w.env), &(&1.caller.job_id == job_id))
      assert Enum.all?(ScriptedLlm.scopes(w.env), &(&1.caller.area == "projects"))
      claims = imported(w, job_id)
      # open area, still queued
      assert Enum.map(claims, & &1.state) == [:proposed, :proposed]
      first = hd(claims)
      assert %{origin: :ingest, import: %{reconciliation: :new}} = first
      assert is_binary(first.source.vault_ref)

      assert job(w, job_id).counts == %{
               proposed: 2,
               duplicates: 0,
               updates: 0,
               deviated: 0,
               dropped: 1,
               phrasings: 0,
               links_suggested: 0,
               links_dropped: 0,
               questions_mode: "batched"
             }

      notices = delivered(w, "role:partner")
      # one summary, not one notice per proposal
      assert [notice] = notices
      assert hd(notice.notice.items).summary =~ "2 proposal(s) to review"
    end

    test "IN2 reconciles: duplicates are skipped, close claims become changes, deviations go to their area" do
      w = world()
      wool = active_claim(w, area: "building-solutions", text: @wool)

      model(w, %{
        "Facades" => [
          claimish(@wool, "uses 8 cm mineral wool in zone B"),
          claimish(
            "Ventilated facade insulation uses 10 cm rock wool in zone B.",
            "Ventilated facade insulation"
          ),
          %{
            "text" => "The Benimaclet client asked for a darker facade colour.",
            "excerpt" => "The client asked for a darker colour",
            "area" => "projects",
            "areaReason" => "project-specific"
          }
        ]
      })

      %{job_id: job_id} =
        ingest(w, "ana", %{
          area: "building-solutions",
          source: %{location: "drive://q.txt", file: file(@doc_text)}
        })

      run_imports(w)

      claims = imported(w, job_id)

      assert Enum.map(claims, &{&1.kind, &1.about, &1.area, &1.import.reconciliation}) == [
               {:change, wool, "building-solutions", :updates},
               {:claim, nil, "projects", :deviated}
             ]

      assert %{proposed: 2, duplicates: 1, updates: 1, deviated: 1} = job(w, job_id).counts
      assert hd(ReviewQueue.review_order(claims)).import.reconciliation == :deviated
    end

    test "IN3 protected areas get a second check; unsupported claims are dropped" do
      w = world()

      model(
        w,
        %{
          "Facades" => [
            claimish(
              "Zone B facades need 8 cm of mineral wool.",
              "uses 8 cm mineral wool in zone B"
            ),
            claimish(
              "Zone B facades must be ventilated by law.",
              "Ventilated facade insulation"
            )
          ]
        },
        &(not String.contains?(&1, "by law"))
      )

      %{job_id: job_id} =
        ingest(w, "luis", %{
          area: "regulations",
          source: %{location: "boe://x", file: file(@doc_text), official: true}
        })

      run_imports(w)

      assert Enum.map(imported(w, job_id), & &1.text) == [
               "Zone B facades need 8 cm of mineral wool."
             ]

      assert length(Enum.filter(llm_calls(w), &String.starts_with?(&1.system, "For each item"))) ==
               1
    end

    test "IN4 resumes after a failure without duplicating proposals, and gives up after the limit" do
      w = world()
      roofs = [claimish("Flat roofs use EPDM.", "uses EPDM membranes")]

      model(w, %{
        "Facades" => [claimish("Facades use 8 cm wool.", "8 cm mineral wool")],
        "Roofs" => {:error, "timeout"}
      })

      %{job_id: job_id} =
        ingest(w, "marta", %{
          area: "projects",
          source: %{location: "drive://q.txt", file: file(@doc_text)}
        })

      assert run_imports(w) == %{finished: [], failed: [], pending: [job_id]}
      assert length(imported(w, job_id)) == 1
      assert %{next_segment: 1, attempts: 1, error: error} = job(w, job_id)
      assert error =~ "segment 1"

      model(w, %{"Roofs" => roofs})
      assert run_imports(w).finished == [job_id]
      assert length(imported(w, job_id)) == 2

      w2 = world()
      model(w2, %{"Facades" => {:error, "down"}, "Roofs" => {:error, "down"}})

      %{job_id: job2} =
        ingest(w2, "marta", %{
          area: "projects",
          source: %{location: "drive://q.txt", file: file(@doc_text)}
        })

      for _ <- 1..3, do: run_imports(w2)
      assert job(w2, job2).status == :failed
    end

    test "IN5 fetches the location when no file is given" do
      w = world()
      Fetcher.register(w.env, "https://example.com/catalogue", @doc_text, "text/plain")
      model(w, %{"Roofs" => [claimish("Flat roofs use EPDM.", "uses EPDM membranes")]})

      ingest(w, "marta", %{
        area: "projects",
        source: %{location: "https://example.com/catalogue"}
      })

      assert length(run_imports(w).finished) == 1
    end
  end

  describe "ingest: changed sources, history and links (ADR-015)" do
    test "IN6 a re-import of a changed document marks the earlier claims suspect; renewal clears it" do
      w = world()
      model(w, %{"Roofs" => [claimish("Flat roofs use EPDM.", "uses EPDM membranes")]})

      %{job_id: job_id} =
        ingest(w, "ana", %{
          area: "building-solutions",
          source: %{location: "drive://q.txt", file: file(@doc_text)}
        })

      run_imports(w)
      [proposal] = imported(w, job_id)
      decide(w, "ana", %{ids: [proposal.id], action: :approve})
      assert claim(w, proposal.id).state == :active

      model(w, %{})

      ingest(w, "ana", %{
        area: "building-solutions",
        source: %{location: "drive://q.txt", file: file(@doc_text <> "\nUpdated.")}
      })

      run_imports(w)
      id = proposal.id

      assert %{state: :suspect, suspicion_causes: [%{root: ^id, origin: :source_changed}]} =
               claim(w, id)

      decide(w, "ana", %{ids: [id], action: :renew})
      assert claim(w, id).state == :active
    end

    test "IN7 historical documents publish historical claims; linkTo creates the dependency on approval" do
      w = world()
      wool = active_claim(w, area: "building-solutions", text: @wool)
      model(w, %{"Roofs" => [claimish("In 2019 flat roofs used EPDM.", "uses EPDM membranes")]})

      %{job_id: job_id} =
        ingest(w, "ana", %{
          area: "building-solutions",
          source: %{location: "drive://2019.txt", file: file(@doc_text)},
          effective_date: ~U[2019-05-01 00:00:00Z],
          link_to: wool
        })

      run_imports(w)
      [p] = imported(w, job_id)
      decide(w, "ana", %{ids: [p.id], action: :approve})

      assert claim(w, p.id).state == :historical
      assert %{from: p.id, to: wool, type: :depends_on} in db(w).edges
    end
  end

  describe "ingest: pre_extracted and custody (ADR-015)" do
    test "IN8 pre_extracted checks fingerprints and needs no model" do
      w = world()
      excerpt = "uses EPDM membranes"

      bad =
        ingest(w, "marta", %{
          area: "projects",
          mode: :pre_extracted,
          source: %{location: "local://notes"},
          claims: [
            %{text: "Flat roofs use EPDM.", excerpt: excerpt, excerpt_fingerprint: "sha256:wrong"}
          ]
        })

      assert %{status: :rejected, violations: [%{code: :fingerprint_mismatch}]} = bad

      ok =
        ingest(w, "marta", %{
          area: "projects",
          mode: :pre_extracted,
          source: %{location: "local://notes"},
          claims: [
            %{
              text: "Flat roofs use EPDM.",
              excerpt: excerpt,
              excerpt_fingerprint: TargetKind.fingerprint(excerpt)
            }
          ]
        })

      run_imports(w)
      assert [%{origin: :local, state: :proposed}] = imported(w, ok.job_id)
      assert llm_calls(w) == []
    end

    test "PF13 an import whose sender a shared configuration does not know yet spends no attempt" do
      w = world()
      line = "Flat roofs use EPDM."

      sent =
        ingest(w, "marta", %{
          area: "projects",
          mode: :pre_extracted,
          source: %{location: "local://notes"},
          claims: [
            %{text: line, excerpt: line, excerpt_fingerprint: TargetKind.fingerprint(line)}
          ]
        })

      {:ok, result} = RunImports.run(Tejente.Knowledge.Test.OldAccess.shared(w.d))

      assert result == %{finished: [sent.job_id], failed: [], pending: []}
      assert %{attempts: 0} = job(w, sent.job_id)
    end

    test "IN8 extract: false and drafts only keep the file, if the area keeps that type" do
      w = world()

      kept =
        ingest(w, "marta", %{
          area: "projects",
          extract: false,
          source: %{location: "drive://q.txt", file: file(@doc_text)}
        })

      assert %{status: :custodied, vault_ref: ref} = kept
      assert is_binary(ref)

      draft =
        ingest(w, "marta", %{
          area: "projects",
          document_state: :draft,
          source: %{location: "drive://d.txt", file: file(@doc_text, "d.txt")}
        })

      assert %{status: :custodied, note: note} = draft
      assert note =~ "not extracted"

      not_kept =
        ingest(w, "ana", %{
          area: "building-solutions",
          extract: false,
          source: %{location: "drive://q.txt", file: file(@doc_text)}
        })

      assert %{status: :rejected, violations: [%{code: :file_type_not_kept}]} = not_kept
      assert OMap.size(db(w).imports) == 0
    end

    test "IN23 pre_extracted with extract: false or a draft is rejected and writes nothing" do
      w = world()
      line = "Flat roofs use EPDM."
      claim = %{text: line, excerpt: line, excerpt_fingerprint: TargetKind.fingerprint(line)}

      {:ok, %{document_id: id}} =
        Tejente.Knowledge.Documents.Application.Deposit.run(w.d, "marta", %{
          request_id: Tejente.Knowledge.Test.Fixture.req(),
          area: "projects",
          title: "Report",
          file: file(@doc_text)
        })

      written = fn ->
        {w.d.documents.list(w.d.scope, %{}), w.d.claims.list(w.d.scope, %{}),
         w.d.imports.runnable(w.d.scope), w.d.events.read(w.d.scope, %{}), db(w).imports}
      end

      before = written.()

      for fields <- [%{extract: false}, %{document_state: :draft}],
          source <- [
            %{source: %{location: "drive://q.txt", file: file(@doc_text)}},
            %{source: %{location: "local://notes"}},
            %{source: %{location: "drive://p.pdf", file: file(@doc_text, "p.pdf")}},
            # custody already keeps it: only a draft gets this far
            if(fields[:document_state], do: %{document_id: id}, else: %{source: %{location: "x"}})
          ] do
        cmd =
          %{area: "projects", mode: :pre_extracted, claims: [claim]}
          |> Map.merge(fields)
          |> Map.merge(source)

        assert %{status: :rejected, violations: [%{code: :pre_extracted_not_kept} = v]} =
                 ingest(w, "marta", cmd)

        assert v.message =~ "remove"
      end

      assert written.() == before
    end

    test "IN8 validates context ids, official sources and links" do
      w = world()

      r =
        ingest(w, "luis", %{
          area: "regulations",
          source: %{location: "x", file: file(@doc_text)},
          context: ["Benimaclet"],
          link_to: "claim_404"
        })

      assert r.violations |> Enum.map(& &1.code) |> Enum.sort() ==
               [:invalid_context, :link_not_found, :official_source_required]
    end

    test "IN1 segment: splits long sections at paragraph boundaries" do
      parts = Segments.segment([%{title: "A", text: "aaaa\n\nbbbb\n\ncccc"}], 10)
      assert parts == [%{title: "A", text: "aaaa\n\nbbbb"}, %{title: "A", text: "cccc"}]
    end
  end

  describe "ingest: phrasings (ADR-039)" do
    test "IN9 a one-segment document asks for the phrasings in the extraction call" do
      w = world()
      q1 = "¿Qué lana usamos en la fachada?"
      q2 = "What wool goes in the ventilated facade?"

      model(
        w,
        %{"" => [%{"text" => @wool, "excerpt" => @wool, "questions" => [q1, q2]}]},
        fn _ -> true end
      )

      r =
        ingest(w, "marta", %{
          area: "projects",
          source: %{location: "drive://one", file: file(@wool)}
        })

      run_imports(w)

      [p] = imported(w, r.job_id)
      assert p.import.questions == [q1, q2]
      # Inline: the extraction call answered them, there is no second one.
      assert length(llm_calls(w)) == 1
      assert job(w, r.job_id).counts.questions_mode == "inline"
      assert job(w, r.job_id).counts.phrasings == 2
    end

    test "IN10 a multi-segment document asks once per batch, after classification" do
      w = world()
      roof = "Flat roof waterproofing uses EPDM membranes."

      model(
        w,
        %{
          "Facades" => [claimish(@wool, @wool)],
          "Roofs" => [
            claimish(
              "Flat roof waterproofing uses EPDM membranes on every project.",
              "Flat roof waterproofing uses EPDM membranes on every project."
            )
          ]
        },
        fn _ -> true end,
        %{
          @wool => ["Which wool for the facade?"],
          "Flat roof waterproofing uses EPDM membranes on every project." => [
            "Which membrane for the roof?",
            "What do we waterproof roofs with?"
          ]
        }
      )

      r =
        ingest(w, "marta", %{
          area: "projects",
          source: %{location: "drive://two", file: file(@doc_text)}
        })

      run_imports(w)

      proposals = imported(w, r.job_id)
      assert Enum.all?(proposals, &(&1.import.questions != []))
      assert job(w, r.job_id).counts.questions_mode == "batched"
      assert job(w, r.job_id).counts.phrasings == 3
    end

    test "IN11 a phrasing that matches a predicted gap proposes closing it" do
      w = world()
      q = "Which wool goes in the ventilated facade?"

      gap = predicted_gap(w, q)
      assert gap

      model(
        w,
        %{"" => [%{"text" => @wool, "excerpt" => @wool, "questions" => [q]}]},
        fn _ -> true end
      )

      r =
        ingest(w, "marta", %{
          area: "projects",
          source: %{location: "drive://gap", file: file(@wool)}
        })

      run_imports(w)
      [p] = imported(w, r.job_id)
      assert p.import.gap == gap
      # The predicted gap was promoted on the way to review.
      assert OMap.get(db(w).gaps, gap).state == :proposed

      assert %{results: [%{ok: true}]} = decide(w, "marta", %{ids: [p.id], action: :approve})
      assert OMap.get(db(w).gaps, gap).state == :resolved
    end

    test "IN12 the review queue and get_claim show the phrasings of a proposal" do
      w = world()
      q = "¿Qué lana usamos en la fachada?"

      model(w, %{"" => [%{"text" => @wool, "excerpt" => @wool, "questions" => [q]}]}, fn _ ->
        true
      end)

      r =
        ingest(w, "marta", %{
          area: "projects",
          source: %{location: "drive://rq", file: file(@wool)}
        })

      run_imports(w)

      {:ok, %{review: %{proposals: [p]}}} = Explore.run(w.d, "marta", %{mode: :to_review})
      assert p.questions == [q]

      {:ok, claim} = GetClaim.run(w.d, "marta", %{id: p.id})
      assert claim.questions == [q]
    end
  end
end
