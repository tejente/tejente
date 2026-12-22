defmodule Tejente.Knowledge.IngestRepeatsTest do
  @moduledoc "IN21–IN22 and EV16 (SPRINT-086): a rule repeated in a document is one proposal with several citations."
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Claims.Application.{Decide, Propose}
  alias Tejente.Knowledge.Documents.Application.{Citations, RetireDocument}
  alias Tejente.Knowledge.Ingest.Application.{Ingest, ListImports, RunImports}
  alias Tejente.Knowledge.Shared.Domain.TargetKind
  alias Tejente.Knowledge.Test.InMemory.{OMap, PagedReader, PlainTextReader, ScriptedLlm}

  defmodule FailsSecondLink do
    @moduledoc "The fragment store, failing the second link this process asks for."
    alias Tejente.Knowledge.Test.InMemory.FragmentStore

    defdelegate excerpts(reader, claim_id), to: FragmentStore
    defdelegate linked(reader, claim_id), to: FragmentStore
    defdelegate list_document(reader, id), to: FragmentStore
    defdelegate list_version(reader, id, version), to: FragmentStore
    defdelegate save_all(tx, fragments), to: FragmentStore
    defdelegate get_many(reader, ids), to: FragmentStore

    def link(tx, claim_id, fragment_id, excerpt) do
      n = Process.get(__MODULE__, 0) + 1
      Process.put(__MODULE__, n)
      if n == 2, do: raise("store down")
      FragmentStore.link(tx, claim_id, fragment_id, excerpt)
    end
  end

  defmodule FailsFirstLink do
    @moduledoc "The fragment store, unable to link."
    alias Tejente.Knowledge.Test.InMemory.FragmentStore

    defdelegate excerpts(reader, claim_id), to: FragmentStore
    defdelegate linked(reader, claim_id), to: FragmentStore
    defdelegate list_document(reader, id), to: FragmentStore
    defdelegate list_version(reader, id, version), to: FragmentStore
    defdelegate save_all(tx, fragments), to: FragmentStore
    defdelegate get_many(reader, ids), to: FragmentStore
    def link(_tx, _claim_id, _fragment_id, _excerpt), do: raise("store down")
  end

  @other "Gutters are always made of folded zinc sheet here."
  @third "Stairs always have a handrail on both sides."
  @rule "Roofs always use a membrane of EPDM on flat decks."
  @area "building-solutions"

  defp world(config \\ %{}, reader \\ PagedReader) do
    w =
      Tejente.Knowledge.Test.Fixture.setup(config: Map.merge(%{suggest_links: :off}, config))

    %{w | d: %{w.d | reader: reader}}
  end

  # Each page is read in a call of its own.
  defp paged_world(config \\ %{}), do: world(Map.merge(%{segment_chars: 70}, config))

  # The model answers the n-th extraction call (from 0) with what is listed for it: the text of a claim
  # that is its own excerpt, or `{text, excerpt}`. Calls are counted from here.
  defp extracting(w, by_call, on_call \\ fn _ -> :ok end) do
    before = extractions(w)

    ScriptedLlm.respond(w.env, fn req ->
      if String.starts_with?(req.system, "You extract atomic") do
        n = extractions(w) - before - 1
        on_call.(n)

        %{"claims" => Enum.map(Map.get(by_call, n, []), &claim_answer/1)}
      else
        %{"questions" => []}
      end
    end)
  end

  defp claim_answer(text) when is_binary(text), do: %{"text" => text, "excerpt" => text}
  defp claim_answer({text, excerpt}), do: %{"text" => text, "excerpt" => excerpt}
  defp claim_answer(%{} = answer), do: answer

  defp extractions(w),
    do:
      Enum.count(ScriptedLlm.calls(w.env), &String.starts_with?(&1.system, "You extract atomic"))

  defp ingest(w, content, actor \\ "ana") do
    {:ok, %{job_id: id}} =
      Ingest.run(w.d, actor, %{
        request_id: req(),
        area: @area,
        source: %{
          location: "drive://manual.txt",
          file: %{content: content, name: "manual.txt", media_type: "text/plain"}
        }
      })

    id
  end

  defp run!(w, id) do
    {:ok, _} = RunImports.run(w.d)
    OMap.get(db(w).imports, id)
  end

  defp import!(w, content), do: run!(w, ingest(w, content))

  defp proposals(w),
    do: db(w).claims |> OMap.values() |> Enum.filter(&(&1.state == :proposed))

  defp pages_of(w, id), do: w.d.fragments.linked(w.d.scope, id) |> Enum.map(& &1.page)

  defp decide(w, id, action) do
    cmd = %{request_id: req(), ids: [id], action: action, reason: "no"}
    {:ok, %{results: [%{ok: true}]}} = Decide.run(w.d, "ana", cmd)
  end

  defp citations(w, id, actor \\ "ana") do
    {:ok, %{citations: found}} = Citations.run(w.d, actor, %{id: id})
    Enum.map(found, &{&1.pages, &1.excerpt})
  end

  defp retire(w, job) do
    cmd = %{request_id: req(), document_id: job.document_id}
    {:ok, _} = RetireDocument.run(w.d, "ana", cmd)
  end

  defp import_notice(w, recipient),
    do: w |> delivered(recipient) |> inspect(limit: :infinity, printable_limit: :infinity)

  # Pages 1 to 7 with the rule on 1, 3 and 7.
  defp manual do
    Enum.map_join(1..7, "\f", fn
      n when n in [1, 3, 7] -> @rule
      n -> "Page #{n} talks about something else entirely, nothing to keep."
    end)
  end

  describe "joining within an import" do
    test "IN21 the same rule on pages 1, 3 and 7 gives one proposal with three citations" do
      w = paged_world()
      extracting(w, %{0 => [@rule], 2 => [@rule], 6 => [@rule]})
      job = import!(w, manual())

      assert [claim] = proposals(w)
      assert pages_of(w, claim.id) == [1, 3, 7]
      assert %{proposed: 1, joined: 2, duplicates: 0} = job.counts

      assert citations(w, claim.id) == [
               {{1, 1}, @rule},
               {{3, 3}, @rule},
               {{7, 7}, @rule}
             ]
    end

    test "IN21 repetitions read in one call are joined too, each cited at its own place" do
      w = world()
      extracting(w, %{0 => [@rule, @rule, @rule]})
      job = import!(w, manual())

      assert [claim] = proposals(w)
      assert pages_of(w, claim.id) == [1, 3, 7]
      assert %{proposed: 1, joined: 2} = job.counts
    end

    test "IN21 another figure keeps two proposals" do
      w = paged_world()
      thirty = "The studio pays every approved supplier invoice within 30 days."
      sixty = "The studio pays every approved supplier invoice within 60 days."
      extracting(w, %{0 => [thirty], 1 => [sixty]})
      w = put_in(w.d.config.duplicate_threshold, 0.8)
      job = import!(w, thirty <> "\f" <> sixty)

      assert [_, _] = proposals(w)
      refute Map.has_key?(job.counts, :joined)
    end

    test "IN21 a sentence and its negation stay two proposals" do
      w = paged_world()
      yes = "The studio pays every approved supplier invoice by transfer."
      no = "The studio never pays every approved supplier invoice by transfer."
      extracting(w, %{0 => [yes], 1 => [no]})
      w = put_in(w.d.config.duplicate_threshold, 0.8)
      import!(w, yes <> "\f" <> no)

      assert [_, _] = proposals(w)
    end

    test "IN21 a claim for another area is kept apart" do
      w = paged_world()

      moved = %{
        "text" => @rule,
        "excerpt" => @rule,
        "area" => "projects",
        "areaReason" => "It is about projects."
      }

      extracting(w, %{0 => [@rule], 1 => [moved]})
      import!(w, @rule <> "\fThe second page. " <> @rule)

      assert proposals(w) |> Enum.map(& &1.area) |> Enum.sort() == [@area, "projects"]
    end

    test "IN21 an import interrupted between two repetitions resumes and still joins them" do
      w = paged_world()
      id = ingest(w, manual())

      # the model is down from the second segment on
      extracting(w, %{0 => [@rule]}, fn n -> if n > 0, do: raise("model down") end)

      assert %{status: :running, next_segment: 1} = run!(w, id)

      # the run starts at the second segment: pages 3 and 7 are its second and sixth calls
      extracting(w, %{1 => [@rule], 5 => [@rule]})
      job = run!(w, id)

      assert job.status == :done
      assert [claim] = proposals(w)
      assert pages_of(w, claim.id) == [1, 3, 7]
      assert %{proposed: 1, joined: 2} = job.counts
    end

    test "IN21 a segment run again adds no citation twice and counts no join twice" do
      w = world()
      extracting(w, %{0 => [@rule, @rule, @rule], 1 => [@rule, @rule, @rule]})
      id = ingest(w, manual())
      failing = %{w | d: %{w.d | fragments: FailsSecondLink}}

      assert %{status: :running, next_segment: 0} = run!(failing, id)
      job = run!(w, id)

      assert job.status == :done
      assert [claim] = proposals(w)
      assert pages_of(w, claim.id) == [1, 3, 7]
      assert %{proposed: 1, joined: 2} = job.counts
    end

    test "IN21 a proposal approved while the import runs still receives citations" do
      w = paged_world()

      extracting(w, %{0 => [@rule], 2 => [@rule]}, fn
        2 -> decide(w, hd(proposals(w)).id, :approve)
        _ -> :ok
      end)

      job = import!(w, manual())

      assert proposals(w) == []
      assert [claim] = db(w).claims |> OMap.values() |> Enum.filter(&(&1.state == :active))
      assert pages_of(w, claim.id) == [1, 3]
      assert %{joined: 1, duplicates: 0} = job.counts
    end

    test "IN21 a rejected proposal receives none and the claim is proposed apart" do
      w = paged_world()

      extracting(w, %{0 => [@rule], 2 => [@rule], 6 => [@rule]}, fn
        2 -> decide(w, hd(proposals(w)).id, :reject)
        _ -> :ok
      end)

      job = import!(w, manual())

      assert [second] = proposals(w)
      assert pages_of(w, second.id) == [3, 7]
      assert %{proposed: 2, joined: 1} = job.counts
    end

    test "IN21 an active claim of before is skipped as a duplicate, not joined" do
      w = paged_world()
      id = active_claim(w, area: @area, text: @rule)
      extracting(w, %{0 => [@rule], 2 => [@rule]})
      job = import!(w, manual())

      assert proposals(w) == []
      assert pages_of(w, id) == []
      assert %{duplicates: 2} = job.counts
      refute Map.has_key?(job.counts, :joined)
    end

    test "IN21 pre_extracted claims are not joined" do
      w = world()

      {:ok, %{job_id: id}} =
        Ingest.run(w.d, "ana", %{
          request_id: req(),
          area: @area,
          mode: :pre_extracted,
          source: %{location: "drive://list.md"},
          claims:
            for _ <- 1..2 do
              %{
                text: @rule,
                excerpt: @rule,
                excerpt_fingerprint: TargetKind.fingerprint(@rule)
              }
            end
        })

      job = run!(w, id)
      assert [_, _] = proposals(w)
      refute Map.has_key?(job.counts, :joined)
    end

    test "IN21 an excerpt with data the area forbids is not added to the first proposal" do
      w = paged_world()
      dirty = @rule <> " Ask a@b.com."
      extracting(w, %{0 => [@rule], 1 => [{@rule, dirty}]})
      job = import!(w, @rule <> "\f" <> dirty)

      assert [claim] = proposals(w)
      assert pages_of(w, claim.id) == [1]
      assert %{proposed: 1, dropped: 1} = job.counts
    end

    test "IN21 text and Markdown are joined too, and cited without a page" do
      w = world(%{segment_chars: 70}, PlainTextReader)
      other = "A different paragraph that says nothing of the sort, at all."
      again = "Again: " <> @rule
      extracting(w, %{0 => [@rule], 2 => [{@rule, again}]})
      job = import!(w, Enum.join([@rule, other, again], "\n\n"))

      assert [claim] = proposals(w)
      assert %{joined: 1} = job.counts
      assert citations(w, claim.id) == [{nil, @rule}, {nil, again}]
    end
  end

  describe "the count of joined ones" do
    test "IN22 is in list_imports and in the notice of whoever sent the document" do
      w = paged_world()
      extracting(w, %{0 => [@rule], 2 => [@rule]})
      job = import!(w, manual())

      assert {:ok, %{imports: [%{counts: %{joined: 1}}]}} = ListImports.run(w.d, "ana")

      assert import_notice(w, "ana") =~ "1 repetition(s) joined"

      # the owner role may not be able to read the document: its notice says nothing of it
      owner = import_notice(w, "role:site-manager")
      assert owner =~ "Import of"
      refute owner =~ "joined"

      event = Enum.find(db(w).events, &(&1.type == "ImportCompleted"))
      refute Map.has_key?(event.data.counts, :joined)
      assert job.counts.joined == 1
    end

    test "IN22 is not told to a sender who can no longer read the document" do
      w = paged_world()
      extracting(w, %{0 => [@rule], 2 => [@rule]})
      job = import!(w, manual())
      retire(w, job)

      assert {:ok, %{imports: [%{counts: counts}]}} = ListImports.run(w.d, "ana")
      refute Map.has_key?(counts, :joined)
    end
  end

  describe "the proposal is decided while the segment is being worked on" do
    # The model says the rule in the first segment, and again in the second next to two more claims;
    # `action` runs once, while the call that starts with `during` is made for the second.
    defp meanwhile(w, during, action) do
      second = [@rule, @other, @third]

      ScriptedLlm.respond(w.env, fn req ->
        cond do
          String.starts_with?(req.system, "You extract atomic") ->
            claims = Enum.at([[@rule], second, [@rule]], extractions(w) - 1, [])
            %{"claims" => Enum.map(claims, &claim_answer/1)}

          true ->
            if String.starts_with?(req.system, during) and extractions(w) == 2 and
                 Process.put(:acted, true) == nil,
               do: action.()

            answer_about(req)
        end
      end)
    end

    defp answer_about(%{system: "You write the questions" <> _, prompt: prompt}) do
      ids = for [_, id] <- Regex.scan(~r/^(\S+): /m, prompt), do: id
      %{"questions" => Enum.map(ids, &%{"id" => &1, "question" => "Which rule is #{&1}?"})}
    end

    defp answer_about(_req), do: %{"links" => []}

    defp three_pages,
      do:
        Enum.join([@rule, "#{@rule} #{@other} #{@third}", "#{@rule} Nothing else is said."], "\f")

    defp first_rule(w), do: Enum.find(proposals(w), &(&1.text == @rule))

    defp rules(w),
      do: db(w).claims |> OMap.values() |> Enum.filter(&(&1.text == @rule))

    for {name, during, config} <- [
          {"the phrasings", "You write the questions", %{}},
          {"the links", "You find the links", %{suggest_links: :document}}
        ] do
      test "IN21 rejected during #{name}, the rule is proposed apart, complete" do
        w = world(Map.merge(%{segment_chars: 170}, unquote(Macro.escape(config))))

        # the links run in a task of their own, which has no `:acted` to read
        meanwhile(w, unquote(during), fn -> decide(w, first_rule(w).id, :reject) end)
        job = import!(w, three_pages())

        assert [%{state: :rejected} = old, %{state: :proposed} = new] =
                 Enum.sort_by(rules(w), &(&1.state != :rejected))

        assert pages_of(w, old.id) == [1]
        assert pages_of(w, new.id) == [2, 3]
        assert new.import.questions != nil
        assert %{proposed: 4, joined: 1} = job.counts
      end
    end

    test "IN21 archived during the phrasings, the rule is proposed apart" do
      w = world(%{segment_chars: 170})

      meanwhile(w, "You write the questions", fn ->
        id = first_rule(w).id
        decide(w, id, :approve)
        decide(w, id, :archive)
      end)

      job = import!(w, three_pages())

      assert [%{state: :archived} = old, %{state: :proposed} = new] =
               Enum.sort_by(rules(w), &(&1.state != :archived))

      assert pages_of(w, old.id) == [1]
      assert pages_of(w, new.id) == [2, 3]
      assert %{joined: 1} = job.counts
    end

    @sixty "The studio pays every approved supplier invoice within 60 days."
    @thirty "The studio pays every approved supplier invoice within 30 days."
    @ninety "The studio pays every approved supplier invoice within 90 days."

    # The import proposes a change to a claim, which is approved while the second segment is worked on.
    defp changed_meanwhile(then_) do
      w = world(%{segment_chars: 130})
      id = active_claim(w, area: @area, text: @sixty)
      w = put_in(w.d.config.duplicate_threshold, 0.8)

      ScriptedLlm.respond(w.env, fn req ->
        cond do
          String.starts_with?(req.system, "You extract atomic") ->
            claims = Enum.at([[@thirty], [@thirty, @other]], extractions(w) - 1, [])
            %{"claims" => Enum.map(claims, &claim_answer/1)}

          true ->
            if extractions(w) == 2 and Process.put(:acted, true) == nil do
              change = Enum.find(proposals(w), &(&1.kind == :change))
              decide(w, change.id, :approve)
              then_.(w, id)
            end

            answer_about(req)
        end
      end)

      job = import!(w, Enum.join([@thirty, "#{@thirty} #{@other}"], "\f"))
      {w, id, job}
    end

    test "IN21 an absorbed change that still says the same takes the citation" do
      {w, id, job} = changed_meanwhile(fn _, _ -> :ok end)

      assert %{joined: 1} = job.counts
      assert citations(w, id) == [{{1, 1}, @thirty}, {{2, 2}, @thirty}]
    end

    test "IN21 an absorbed change whose claim was changed again takes no more" do
      {w, _id, job} =
        changed_meanwhile(fn w, id ->
          {:ok, %{claim_id: again}} =
            Propose.run(w.d, "ana", %{
              request_id: req(),
              type: :change,
              about: id,
              area: @area,
              text: @ninety,
              source: %{location: "drive://later.txt"}
            })

          decide(w, again, :approve)
        end)

      refute Map.has_key?(job.counts, :joined)
      assert [apart] = Enum.filter(proposals(w), &(&1.text == @thirty))
      assert citations(w, apart.id) == [{{2, 2}, @thirty}]
    end
  end

  describe "a segment run again with another answer" do
    # Two segments that both hold the three rules. The first run proposes what `first` says and fails
    # before the segment is saved; the second is answered by `again` and then by `next`.
    defp run_twice(store, first, again, next) do
      w = world(%{segment_chars: 200})
      page = Enum.join([@rule, @other, @third], " ")
      extracting(w, %{0 => first})
      id = ingest(w, page <> "\f" <> page)

      assert %{status: :running, next_segment: 0} =
               run!(%{w | d: %{w.d | fragments: store}}, id)

      extracting(w, %{0 => again, 1 => next})
      {w, run!(w, id)}
    end

    # what each proposal cites: page and excerpt. A claim of these tests is its own excerpt.
    defp cited(w) do
      Map.new(proposals(w), fn claim ->
        {claim.text, for({{page, _}, excerpt} <- citations(w, claim.id), do: {page, excerpt})}
      end)
    end

    defp at(text, pages), do: Enum.map(pages, &{&1, text})

    defp texts(w), do: w |> proposals() |> Enum.map(& &1.text) |> Enum.sort()

    test "IN21 in another order, each rule keeps its own proposal" do
      {w, job} =
        run_twice(FailsSecondLink, [@rule, @other], [@other, @rule], [@rule, @other])

      assert texts(w) == Enum.sort([@rule, @other])
      assert cited(w) == %{@rule => at(@rule, [1, 2]), @other => at(@other, [1, 2])}
      assert %{proposed: 2, joined: 2} = job.counts
    end

    # EV12 (SPRINT-084) holds: the number of a stored claim answers with it, whatever is said there now
    test "IN21 with another first claim, the new one is dropped there and never joined to the old one" do
      {w, job} = run_twice(FailsFirstLink, [@rule], [@other], [@other])

      assert texts(w) == Enum.sort([@rule, @other])
      assert cited(w) == %{@rule => at(@rule, [1]), @other => at(@other, [2])}
      assert %{proposed: 2, dropped: 1} = job.counts
      refute Map.has_key?(job.counts, :joined)
    end

    test "IN21 with fewer claims, what was proposed still takes its repetitions" do
      {w, job} = run_twice(FailsSecondLink, [@rule, @other], [@other], [@rule, @other])

      assert texts(w) == Enum.sort([@rule, @other])
      assert cited(w) == %{@rule => at(@rule, [1, 2]), @other => at(@other, [1, 2])}
      assert %{proposed: 1, joined: 2} = job.counts
    end

    test "IN21 with more claims, each is proposed once" do
      {w, job} =
        run_twice(FailsSecondLink, [@rule, @other], [@third, @rule, @other, @third], [@third])

      assert texts(w) == Enum.sort([@rule, @other, @third])

      assert cited(w) == %{
               @rule => at(@rule, [1]),
               @other => at(@other, [1]),
               @third => at(@third, [1, 2])
             }

      assert %{proposed: 3, joined: 1, dropped: 1} = job.counts
    end
  end

  describe "citations" do
    test "EV16 name, version and the pages of one excerpt together" do
      w = paged_world()
      p4 = "Page four ends saying that walls take mineral"
      p5 = "wool of eight centimetres in zone B, says page five."
      excerpt = "walls take mineral wool of eight centimetres"
      # pages 1 to 4 are read in one call and page 5 in the next
      extracting(w, %{0 => [{"Walls take mineral wool.", excerpt}]})
      import!(w, Enum.join(["a", "b", "c", p4, p5], "\f"))

      assert [claim] = proposals(w)

      assert {:ok, %{citations: [citation]}} = Citations.run(w.d, "ana", %{id: claim.id})
      assert %{name: "manual.txt", version: 1, pages: {4, 5}, excerpt: ^excerpt} = citation
    end

    for {name, first, pages} <- [
          {"first", "Page four ends saying", {1, 1}},
          {"second", "says page five", {2, 2}}
        ] do
      test "EV16 a two-page excerpt keeps both pages when its #{name} fragment had another one" do
        w = world(%{segment_chars: 200})
        long = "walls take mineral wool of eight centimetres"
        text = "Walls take mineral wool."
        extracting(w, %{0 => [{text, unquote(first)}, {text, long}]})

        import!(
          w,
          "Page four ends saying that walls take mineral\f" <>
            "wool of eight centimetres in zone B, says page five."
        )

        assert [claim] = proposals(w)
        found = citations(w, claim.id)
        assert {unquote(Macro.escape(pages)), unquote(first)} in found
        assert {{1, 2}, long} in found
        assert length(found) == 2
      end
    end

    test "EV16 whoever cannot read the document gets none, and a retired one gives none" do
      w = paged_world()
      extracting(w, %{0 => [@rule]})
      job = import!(w, manual())
      assert [claim] = proposals(w)
      decide(w, claim.id, :approve)

      assert [_] = citations(w, claim.id)
      retire(w, job)
      assert citations(w, claim.id) == []
      assert citations(w, claim.id, "pedro") == []
    end

    test "EV16 an approved change shows the citations of the document it came from" do
      w = paged_world()
      before = "The studio pays every approved supplier invoice within 60 days."
      after_ = "The studio pays every approved supplier invoice within 30 days."
      id = active_claim(w, area: @area, text: before)
      w = put_in(w.d.config.duplicate_threshold, 0.8)
      extracting(w, %{0 => [after_], 1 => [after_]})
      import!(w, after_ <> "\f" <> after_)

      assert [%{kind: :change} = change] = proposals(w)
      assert [_, _] = citations(w, change.id)
      assert citations(w, id) == []

      decide(w, change.id, :approve)
      assert citations(w, id) == [{{1, 1}, after_}, {{2, 2}, after_}]
    end

    test "EV16 a claim proposed by hand or pre_extracted has none" do
      w = world()
      id = active_claim(w, area: @area, text: @rule)
      assert citations(w, id) == []

      {:ok, %{job_id: job}} =
        Ingest.run(w.d, "ana", %{
          request_id: req(),
          area: @area,
          mode: :pre_extracted,
          source: %{
            location: "drive://list.txt",
            file: %{content: "Zinc on the gutters.", name: "list.txt", media_type: "text/plain"}
          },
          claims: [
            %{
              text: "Zinc on the gutters.",
              excerpt: "Zinc on the gutters.",
              excerpt_fingerprint: TargetKind.fingerprint("Zinc on the gutters.")
            }
          ]
        })

      run!(w, job)
      assert [claim] = proposals(w)
      assert citations(w, claim.id) == []
    end

    test "EV16 a claim the actor cannot see has no citations to ask for" do
      w = world()
      assert {:error, %{code: :not_found}} = Citations.run(w.d, "pedro", %{id: "claim_nope"})
    end
  end
end
