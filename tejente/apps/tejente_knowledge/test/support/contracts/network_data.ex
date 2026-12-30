defmodule Tejente.Knowledge.Test.Contracts.NetworkDataContract do
  @moduledoc false

  defmacro __using__(_opts) do
    [
      quote location: :keep do
        import Tejente.Knowledge.Test.Contracts.Helpers

        describe "NetworkData" do
          test "CT6 removes everything of a network, keeps its status and leaves the others whole" do
            a = adapters()
            b = %{a | d: %{a.d | scope: other_scope(a)}}
            empty = stored(a)

            fill(a)
            fill(b)
            :ok = a.d.network_status.record(a.d.scope, :deleted)
            full = stored(b)

            assert a.d.network_data.any?(a.d.scope)

            # every read finds something before the purge, so an empty one afterwards means it was removed
            for {key, value} <- stored(a),
                do: assert(value != empty[key], "#{key} has nothing to remove")

            assert a.d.network_data.purge(a.d.scope) == :ok
            assert stored(a) == empty
            assert a.d.network_status.status(a.d.scope) == :deleted
            assert stored(b) == full
            refute a.d.network_data.any?(a.d.scope)
            assert a.d.network_data.any?(b.d.scope)

            # it is idempotent
            assert a.d.network_data.purge(a.d.scope) == :ok
            assert stored(a) == empty
            assert stored(b) == full
          end
        end
      end,
      quote location: :keep do
        # One row of everything Knowledge stores about a network.
        defp fill(a) do
          s = a.d.scope
          d = a.d

          write(a, fn tx ->
            :ok = d.events.append(tx, [event("event_1")])
            :ok = d.idempotency.save(tx, "k1", %{n: 1})
            :ok = d.claims.save(tx, claim("c1"))
            :ok = d.gaps.save(tx, gap("g1"))
            :ok = d.disputes.save(tx, dispute("d1"))
            :ok = d.subscriptions.save(tx, sub("s1", %{claim: "c1"}))
            :ok = d.imports.save(tx, job("i1", :pending))
            :ok = d.guides.add_example(tx, "regulations", %{kind: :approved, claim_text: "t"})
            :ok = d.graph.add(tx, dep("c1", "c2"))
            :ok = d.vectors.upsert(tx, "c1", axis(0), %{kind: :claim, model: "m"})
            :ok = d.lexical.upsert(tx, "c1", "wool", %{kind: :claim, origin: :text})
            :ok = d.outbox.enqueue(tx, item("n1"))
            :ok = d.documents.save(tx, document("doc1"))
            :ok = d.fragments.save_all(tx, [fragment("doc1", 1, 0)])
            :ok = d.fragments.link(tx, "c1", "doc1:v1:0")
            :ok = d.work.save(tx, work("w1"))
            :ok = d.work_notes.add(tx, work_note("w1", 1))
            :ok = d.dependencies.save(tx, dependency("w1", "w2"))
            :ok = d.skills.save(tx, skill("s1"))
            :ok = d.skills.save_version(tx, skill_version("sv1"))
            :ok = d.skills.save_install(tx, skill_install("in1"))
            :ok = d.skills.save_refusal(tx, refusal())
            :ok = d.onboarding.mark_declined(tx, "ana", day(10))
            :ok = d.pointers.save(tx, pointer("p1"))
            :ok = d.pointers.save_revision(tx, pointer_revision("r1"))
            :ok = d.pointers.put_link(tx, pointer_link("p1", "c1"))
            :ok = d.entities.save(tx, entity("e1", aliases: ["called"]))
            :added = d.entities.add_link(tx, "e1", :claim, "c1")
            :ok = d.entities.save_type(tx, entity_type("client"))
            :ok = d.entities.save_tombstone(tx, tombstone("e9"))
            :ok = d.handoffs.save(tx, handoff("h1"))
            :ok = d.access_requests.save_request(tx, access_request("ar1"))
            :ok = d.access_requests.save_grant(tx, access_grant("ag1"))
            :ok = d.workflows.save(tx, workflow("f1"))
            :ok = d.workflows.save_version(tx, workflow_version("v1"))
            :ok = d.cases.save(tx, stored_case("case1"))
            :ok = d.forms.save(tx, form("form_1"))
            :ok = d.forms.save_version(tx, form_version("form_1", 1))
            :ok = d.forms.save_submission(tx, submission("fs1"))
            :ok = d.forms.save_day(tx, "form_1", ~D[2026-12-10], form_day(1))
            :ok = d.trays.note(tx, "ClaimPublished")
          end)

          :ok = d.usage.record(s, usage(result_ids: ["c1"], answered: true))
          :ok = d.ai_usage.record(s, ai_call("1"))
          :ok = d.questions.save(s, "c1", 1, ["why?"])
          :ok = d.verdicts.save(s, "h1", "c1", 1, "m", %{score: 0.5, confidence: 0.5})
          :ok = d.trays.request(s, tray("k-1"))
          :ok = d.trays.put(s, tray("k-1", ready: true), [tray_item(:gap, "g1")], :all)
        end
      end,
      quote location: :keep do
        # Every kind of row, as its port reads it.
        defp stored(a) do
          s = a.d.scope
          d = a.d
          all = %{from: day(1), to: day(28)}

          %{
            events: d.events.head(s),
            idempotency: d.idempotency.get(s, "k1"),
            claims: d.claims.get(s, "c1"),
            claim_states: d.claims.get_at(s, "c1", day(28)),
            gaps: d.gaps.get(s, "g1"),
            disputes: d.disputes.get(s, "d1"),
            subscriptions: d.subscriptions.get(s, "s1"),
            imports: d.imports.get(s, "i1"),
            guides: d.guides.similar(s, "regulations", "t", 5),
            edges: d.graph.exists?(s, dep("c1", "c2")),
            vectors: d.vectors.indexed(s, ["c1"]),
            lexical: d.lexical.search(s, "wool", 5, %{}),
            outbox: d.outbox.pending(s, 5),
            documents: d.documents.get(s, "doc1"),
            fragments: d.fragments.list_document(s, "doc1"),
            claim_fragments: d.fragments.linked(s, "c1"),
            work: d.work.get(s, "w1"),
            work_notes: d.work_notes.page(s, "w1", nil, 10),
            dependencies: d.dependencies.of_works(s, ["w1"]),
            skills: d.skills.get(s, "s1"),
            skill_versions: d.skills.get_version(s, "sv1"),
            skill_installs: d.skills.installs(s, "s1"),
            skill_refusals: d.skills.get_refusal(s, "s1", "ana", "k-1"),
            onboarding_choices: d.onboarding.get(s, "ana"),
            pointers: d.pointers.get(s, "p1"),
            pointer_revisions: d.pointers.get_revision(s, "r1"),
            pointer_links: d.pointers.links_of(s, "p1"),
            entities: d.entities.get(s, "e1"),
            entity_names: d.entities.find_by_names(s, ["called"]),
            entity_links: d.entities.links(s, "e1"),
            entity_types: d.entities.list_types(s, %{}),
            tombstones: d.entities.get_tombstone(s, "e9"),
            handoffs: d.handoffs.get(s, "h1"),
            access_requests: d.access_requests.get_request(s, "ar1"),
            access_grants: d.access_requests.get_grant(s, "ag1"),
            workflows: d.workflows.get(s, "f1"),
            workflow_versions: d.workflows.get_version(s, "v1"),
            cases: d.cases.get(s, "case1"),
            forms: d.forms.get(s, "form_1"),
            form_versions: d.forms.get_version(s, "form_1", 1),
            form_submissions: d.forms.get_submission(s, "fs1"),
            form_days: d.forms.day(s, "form_1", ~D[2026-12-10]),
            usage: d.usage.list(s, %{}),
            ai_usage: d.ai_usage.total(s, all) |> Decimal.to_integer(),
            questions: d.questions.get(s, "c1", 1),
            verdicts: d.verdicts.get(s, "h1", "c1", 1, "m"),
            trays: d.trays.list(s),
            tray_items: d.trays.items(s, "k-1"),
            tray_changes: d.trays.changes(s, 10) |> Enum.map(& &1.type)
          }
        end
      end
    ]
  end
end
