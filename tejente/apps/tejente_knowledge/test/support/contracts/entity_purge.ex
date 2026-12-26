defmodule Tejente.Knowledge.Test.Contracts.EntityPurgeContract do
  @moduledoc false

  # One entity (`entity_gone`, its claim and its pointer) among rows that must survive it.
  defmacro __using__(_opts) do
    [
      quote location: :keep do
        import Tejente.Knowledge.Test.Contracts.Helpers

        describe "EntityPurge" do
          test "CT6 removes what derives from the entity and its claims, and counts it table by table" do
            a = adapters()
            fill_purge(a)

            assert write(a, &a.d.purge.purge(&1, purge_request())) == %{
                     gaps: ["gap_predicted"],
                     rows: %{
                       "events" => 7,
                       "disputes" => 2,
                       "claims" => 1,
                       "claim_states" => 2,
                       "vector_index" => 4,
                       "lexical_index" => 4,
                       "question_cache" => 2,
                       "answer_verdicts" => 2,
                       "claim_fragments" => 2,
                       "gaps" => 2,
                       "usage_log" => 3,
                       "edges" => 2,
                       "subscriptions" => 1,
                       "notice_outbox" => 2,
                       "idempotency" => 2,
                       "handoffs" => 2,
                       "guide_examples" => 2,
                       "work_items" => 1,
                       "entity_links" => 2,
                       "pointer_links" => 2
                     }
                   }

            assert purge_state(a) == %{
                     purged: ~w(e1 e2 e3 e4 e5 e6 e7),
                     whole: ~w(e8 e9),
                     disputes: ~w(dispute_kept),
                     claims: ~w(claim_kept),
                     claim_states: ~w(claim_kept),
                     vectors: ~w(claim_kept),
                     lexical: ~w(claim_kept),
                     questions: ~w(claim_kept),
                     verdicts: ~w(claim_kept),
                     fragments: ~w(claim_kept),
                     excerpts: ~w(claim_kept),
                     gaps: ~w(gap_declared gap_other),
                     usage: ["kept", "who is ab?"],
                     edges: ["claim_kept>claim_other"],
                     subscriptions: ~w(s_area s_kept),
                     outbox: ~w(n_kept),
                     idempotency: ~w(claim_gone:kept),
                     handoffs: ~w(h_kept),
                     guides: ["kept text"],
                     work: %{"w1" => ["claim_kept"], "w2" => ["claim_kept"], "w3" => []},
                     entity_links: %{"entity_gone" => [], "entity_kept" => ["claim_gone"]},
                     pointer_links: ["claim_kept"]
                   }
          end

          test "CT6 purges nothing when asked for nothing, or when its transaction fails" do
            a = adapters()
            fill_purge(a)
            before = purge_state(a)
            nothing = %{entities: [], claims: [], texts: [""], names: ["ab"]}

            assert write(a, &a.d.purge.purge(&1, nothing)) == %{rows: %{}, gaps: []}

            assert_raise RuntimeError, "boom", fn ->
              write(a, fn tx ->
                a.d.purge.purge(tx, purge_request())
                raise "boom"
              end)
            end

            assert purge_state(a) == before
          end

          test "CT6 purges one network only" do
            a = adapters()
            b = %{a | d: %{a.d | scope: other_scope(a)}}
            fill_purge(a)
            fill_purge(b)
            before = purge_state(b)

            write(a, &a.d.purge.purge(&1, purge_request()))

            assert purge_state(b) == before
          end

          test "CT6 takes nothing away for a name that folds to nothing or to under three letters" do
            a = adapters()

            questions = %{
              "empty" => "",
              "punct" => "?!",
              "si" => "si?",
              "km" => "how many km?"
            }

            ask(a, questions)

            # each is three letters or more as `Entity.fold/1` writes it, but not once the table folds it
            names = ["ʼʼʼ", "²²²", "siʻ", "km²"]

            purged =
              Map.new(names, fn name ->
                request = %{entities: [], claims: [], texts: [], names: [name]}
                {name, write(a, &a.d.purge.purge(&1, request))}
              end)

            assert purged == Map.new(names, &{&1, %{rows: %{}, gaps: []}})
            assert asked(a, questions) == Map.keys(questions) |> Enum.sort()
            assert usage_questions(a) == Map.values(questions) |> Enum.sort()
          end

          test "CT6 matches a name only as whole words, and a health gap only by its opening" do
            a = adapters()

            gone = %{
              "named" => "About Søren Ltd?",
              "health" => "A pointer (pointer_gone) has no owner"
            }

            kept = %{
              "prefix" => "About Søren Ltda?",
              "suffix" => "who is XSøren Ltd?",
              "middle" => "who is XSøren Ltda?",
              "other_words" => "what is (pointer_gone)?"
            }

            ask(a, Map.merge(gone, kept))
            request = %{entities: [], claims: [], texts: [], names: ["søren ltd"]}
            request = Map.put(request, :pointers, ["pointer_gone"])

            assert %{rows: %{"usage_log" => 1, "gaps" => 2}, gaps: ["named"]} =
                     write(a, &a.d.purge.purge(&1, request))

            # a use is matched by the name only, so the two that name the pointer stay
            assert asked(a, Map.merge(gone, kept)) == Map.keys(kept) |> Enum.sort()
            assert usage_questions(a) == Enum.sort([gone["health"] | Map.values(kept)])
          end
        end
      end,
      quote location: :keep do
        # A use and a predicted gap for each question, the gap under the key of the question.
        defp ask(a, questions) do
          write(a, fn tx ->
            for {id, question} <- questions,
                do: :ok = a.d.gaps.save(tx, gap(id, kind: :predicted, question: question))
          end)

          for {_id, question} <- questions,
              do: :ok = a.d.usage.record(a.d.scope, usage(question: question))
        end

        # The keys whose gap is still there.
        defp asked(a, questions),
          do: questions |> Map.keys() |> Enum.filter(&a.d.gaps.get(a.d.scope, &1)) |> Enum.sort()

        defp usage_questions(a),
          do: a.d.usage.list(a.d.scope, %{}) |> Enum.map(& &1.question) |> Enum.sort()
      end,
      quote location: :keep do
        defp purge_request do
          %{
            entities: ["entity_gone"],
            claims: ["claim_gone"],
            texts: ["gone text", "gone excerpt", ""],
            # folded as `Entity.fold/1` does; a name under three letters takes nothing away
            names: ["søren ltd", "ab"],
            pointers: ["pointer_gone"],
            revisions: ["rev_gone"]
          }
        end

        # the streams of the events, in the order of their ids `e1`…`e9`
        defp purge_streams do
          ~w(claim:claim_gone claim:claim_gone entity:entity_gone dispute:dispute_gone
             pointer:pointer_gone gap:gap_predicted gap:gap_health claim:claim_kept gap:gap_declared)
        end
      end,
      quote location: :keep do
        # what names the claims, the entity or the pointer in its payload, beside what survives
        defp fill_purge_mentions(d, tx) do
          for {id, about} <- [
                {"n_gone", "claim_gone"},
                {"n_revision", "rev_gone"},
                {"n_kept", "claim_kept"}
              ] do
            notice = item(id)
            event = %{notice.event | stream: "claim:#{about}"}
            :ok = d.outbox.enqueue(tx, %{notice | about: about, event: event})
          end

          :ok = d.idempotency.save(tx, "claim_gone:first", %{id: "claim_gone"})
          :ok = d.idempotency.save(tx, "second", %{id: "rev_gone"})
          # only the result is looked at, not the key
          :ok = d.idempotency.save(tx, "claim_gone:kept", %{id: "claim_kept"})

          for {id, anchor} <- [
                {"h_claim", "claim_gone"},
                {"h_entity", "entity_gone"},
                {"h_kept", "claim_kept"}
              ],
              do: :ok = d.handoffs.save(tx, handoff(id, anchor: anchor))

          for example <- [
                %{kind: :approved, claim_text: "gone text"},
                %{kind: :approved, claim_text: "edited", excerpt: "gone excerpt"},
                %{kind: :approved, claim_text: "kept text"}
              ],
              do: :ok = d.guides.add_example(tx, "regulations", example)
        end

        defp fill_purge(a) do
          s = a.d.scope
          d = a.d

          write(a, fn tx ->
            events =
              for {stream, n} <- Enum.with_index(purge_streams(), 1),
                  do: event("e#{n}", stream: stream, data: %{note: "text"})

            :ok = d.events.append(tx, events)

            for id <- ~w(claim_gone claim_gone claim_kept),
                do: :ok = d.claims.save(tx, claim(id))

            :ok = d.disputes.save(tx, dispute("dispute_gone", claim: "claim_gone"))

            :ok =
              d.disputes.save(
                tx,
                dispute("dispute_against", claim: "claim_kept", against: "claim_gone")
              )

            :ok = d.disputes.save(tx, dispute("dispute_kept", claim: "claim_kept"))

            for {id, claim, origin} <- [
                  {"claim_gone", "claim_gone", :text},
                  {"claim_gone#q1", "claim_gone", :alias},
                  {"gap_predicted", "gap_predicted", :text},
                  {"gap_health", "gap_health", :text},
                  {"claim_kept", "claim_kept", :text}
                ] do
              meta = %{claim_id: claim, origin: origin, kind: :claim}
              :ok = d.vectors.upsert(tx, id, axis(0), Map.put(meta, :model, "m"))
              :ok = d.lexical.upsert(tx, id, "wool", meta)
            end

            fragments = [fragment("doc1", 1, 0), fragment("doc1", 1, 1)]
            :ok = d.fragments.save_all(tx, fragments)
            :ok = d.fragments.link(tx, "claim_gone", "doc1:v1:0", "literal text of a document")
            :ok = d.fragments.link(tx, "claim_gone", "doc1:v1:1")
            :ok = d.fragments.link(tx, "claim_kept", "doc1:v1:0")

            :ok =
              d.gaps.save(
                tx,
                gap("gap_predicted", kind: :predicted, question: "About SØREN, Ltd.?")
              )

            :ok = d.gaps.save(tx, gap("gap_declared", question: "About Søren Ltd?"))
            :ok = d.gaps.save(tx, gap("gap_other", kind: :predicted, question: "About ab?"))

            :ok =
              d.gaps.save(
                tx,
                gap("gap_health", question: "How is the data of it (pointer_gone)?")
              )

            for edge <- [
                  dep("claim_gone", "claim_kept"),
                  dep("claim_kept", "claim_gone"),
                  dep("claim_kept", "claim_other")
                ],
                do: :ok = d.graph.add(tx, edge)

            :ok = d.subscriptions.save(tx, sub("s_gone", %{claim: "claim_gone"}))
            :ok = d.subscriptions.save(tx, sub("s_kept", %{claim: "claim_kept"}))
            # an area whose tag names the claim is not a follower of the claim
            :ok =
              d.subscriptions.save(
                tx,
                sub("s_area", %{area: "regulations", tag: "claim_gone"})
              )

            fill_purge_mentions(d, tx)

            gone = %{type: :claim, id: "claim_gone"}
            kept = %{type: :claim, id: "claim_kept"}
            :ok = d.work.save(tx, work("w1", links: [gone, kept]))
            :ok = d.work.save(tx, work("w2", links: [kept]))
            :ok = d.work.save(tx, work("w3", title: "about claim_gone"))

            :added = d.entities.add_link(tx, "entity_gone", :claim, "claim_gone")
            :added = d.entities.add_link(tx, "entity_gone", :claim, "claim_kept")
            :added = d.entities.add_link(tx, "entity_kept", :claim, "claim_gone")

            :ok = d.pointers.put_link(tx, pointer_link("p1", "claim_gone"))
            :ok = d.pointers.put_link(tx, pointer_link("p1", "entity_gone", "n", :entity))
            :ok = d.pointers.put_link(tx, pointer_link("p1", "claim_kept"))
          end)

          for {question, result_ids} <- [
                {"returned", ["claim_gone"]},
                {"who is Søren Ltd?", ["claim_gone"]},
                {"who is Søren Ltd?", []},
                {"who is ab?", []},
                {"kept", ["claim_kept"]}
              ],
              do: :ok = d.usage.record(s, usage(question: question, result_ids: result_ids))

          for {claim, version} <- [{"claim_gone", 1}, {"claim_gone", 2}, {"claim_kept", 1}] do
            :ok = d.questions.save(s, claim, version, ["why?"])

            :ok =
              d.verdicts.save(s, "h1", claim, version, "m", %{score: 0.5, confidence: 0.5})
          end
        end
      end,
      quote location: :keep do
        defp purge_state(a) do
          s = a.d.scope
          d = a.d
          claims = ~w(claim_gone claim_kept claim_other)
          present = fn ids, read -> Enum.filter(ids, &(read.(&1) not in [nil, []])) end

          {purged, whole} =
            d.events.read(s, %{})
            |> Enum.to_list()
            |> Enum.split_with(&(&1.data == %{purged: true}))

          %{
            purged: ids(purged),
            whole: ids(whole),
            disputes:
              present.(~w(dispute_gone dispute_against dispute_kept), &d.disputes.get(s, &1)),
            claims: present.(claims, &d.claims.get(s, &1)),
            claim_states: present.(claims, &d.claims.get_at(s, &1, day(28))),
            vectors: d.vectors.indexed(s, claims ++ ~w(claim_gone#q1 gap_predicted gap_health)),
            lexical: d.lexical.search(s, "wool", 10, %{origins: [:text, :alias]}) |> ids(),
            questions:
              present.(claims, &(d.questions.get(s, &1, 1) || d.questions.get(s, &1, 2))),
            verdicts:
              present.(
                claims,
                &(d.verdicts.get(s, "h1", &1, 1, "m") || d.verdicts.get(s, "h1", &1, 2, "m"))
              ),
            fragments: present.(claims, &d.fragments.linked(s, &1)),
            excerpts: Enum.filter(claims, &(d.fragments.excerpts(s, &1) not in [nil, %{}])),
            gaps:
              present.(~w(gap_predicted gap_declared gap_health gap_other), &d.gaps.get(s, &1)),
            usage: d.usage.list(s, %{}) |> Enum.map(& &1.question) |> Enum.sort(),
            edges:
              for(
                from <- claims,
                to <- claims,
                d.graph.exists?(s, dep(from, to)),
                do: "#{from}>#{to}"
              ),
            subscriptions: d.subscriptions.for_recipient(s, "pedro") |> ids() |> Enum.sort(),
            outbox: d.outbox.pending(s, 10) |> ids(),
            idempotency:
              present.(
                ["claim_gone:first", "second", "claim_gone:kept"],
                &d.idempotency.get(s, &1)
              ),
            handoffs: present.(~w(h_claim h_entity h_kept), &d.handoffs.get(s, &1)),
            guides: d.guides.similar(s, "regulations", "x", 10) |> Enum.map(& &1.claim_text),
            work:
              Map.new(~w(w1 w2 w3), fn id ->
                {id, Enum.map(d.work.get(s, id).links, & &1.id)}
              end),
            entity_links:
              Map.new(~w(entity_gone entity_kept), fn id ->
                {id, Enum.map(d.entities.links(s, id), & &1.target_id)}
              end),
            pointer_links: d.pointers.links_of(s, "p1") |> Enum.map(& &1.from_id)
          }
        end
      end
    ]
  end
end
