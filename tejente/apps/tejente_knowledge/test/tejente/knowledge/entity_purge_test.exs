defmodule Tejente.Knowledge.EntityPurgeTest do
  @moduledoc """
  EN21 (ADR-060, SPRINT-023): deleting an entity purges, table by table, every text derived from it and from
  its exclusive claims, on real Postgres. The inventory of the tenant tables is checked against the tables
  that exist: a table with derived text that nobody classified fails here.
  """
  use ExUnit.Case, async: false

  import Tejente.Knowledge.Test.Fixture, except: [setup: 0, setup: 1]

  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Disputes.Application.Dispute
  alias Tejente.Knowledge.Entities.Application.{Create, DeclareType, Delete, Link}
  alias Tejente.Knowledge.Entities.Infrastructure.EctoEntityPurge
  alias Tejente.Knowledge.Gaps.Application.ReportGap
  alias Tejente.Knowledge.Gaps.Domain.Gap
  alias Tejente.Knowledge.Graph.Application.Link, as: GraphLink
  alias Tejente.Knowledge.Handoffs.Application.Send
  alias Tejente.Knowledge.Pointers.Application.Propose, as: ProposePointer
  alias Tejente.Knowledge.Pointers.Domain.PointerLink
  alias Tejente.Knowledge.Search.Application.Search
  alias Tejente.Knowledge.Shared.Infrastructure.{Repo, TenantGuard}
  alias Tejente.Knowledge.Subscriptions.Application.Subscribe
  alias Tejente.Knowledge.Test.Postgres
  alias Tejente.Knowledge.Work.Application.Create, as: CreateWork

  @moduletag :postgres

  @muse %{key: "muse", key_id: "k-muse"}
  @claim_text "Benimaclet settles its invoices in 30 days and wants Tuesday deliveries."
  @shared_text "The zorbulon glossary term is shared by two clients."
  @other_text "Mineral wool of 8 cm goes in zone B of the facade."
  @questions ["How soon does Benimaclet settle invoices?"]
  # what the entity is called by and what its claims say: none of it may stay anywhere
  @needles [
    "Residencial Benimaclet",
    "Benimaclet SL",
    "CLI-0042",
    @claim_text,
    "How soon does Benimaclet settle invoices?",
    "Benimaclet changed its terms",
    "ana@benimaclet.example"
  ]

  setup_all do: Postgres.real_connections()

  setup do
    w = Postgres.world()

    for name <- ["cliente", "otro"] do
      {:ok, _} =
        DeclareType.run(w.d, "marta", %{
          request_id: req(),
          area: "projects",
          name: name,
          kind: :generic
        })
    end

    %{w: w}
  end

  defp create!(w, fields) do
    {:ok, %{entity_id: id}} =
      Create.run(
        w.d,
        "marta",
        Map.merge(%{request_id: req(), area: "projects", type: "cliente"}, Map.new(fields))
      )

    id
  end

  defp hang!(w, entity, target),
    do: {:ok, _} = Link.run(w.d, "marta", %{request_id: req(), id: entity, target: target})

  defp claim!(w, text), do: active_claim(w, area: "projects", text: text)

  # A world in which every table that can keep derived text has a row that does.
  defp populate(w) do
    entity =
      create!(w,
        name: "Residencial Benimaclet",
        aliases: ["Benimaclet SL"],
        external_id: "CLI-0042"
      )

    other = create!(w, name: "Otro Cliente", type: "otro")
    exclusive = claim!(w, @claim_text)
    shared = claim!(w, @shared_text)
    unrelated = claim!(w, @other_text)
    # as the fill of the words would leave the text of a claim it could not write (PF44)
    Repo.query!(
      "INSERT INTO knowledge.lexical_words_pending (network_id, id) VALUES ($1, $2)",
      [w.d.scope.network_id, exclusive]
    )

    for target <- [exclusive, shared], do: hang!(w, entity, target)
    hang!(w, other, shared)

    {:ok, %{work_id: work}} =
      CreateWork.run(w.d, "marta", %{
        request_id: req(),
        area: "projects",
        title: "Review the Benimaclet contract",
        links: [%{type: :claim, id: exclusive}]
      })

    hang!(w, entity, work)

    {:ok, %{gap_id: gap}} =
      ReportGap.run(w.d, "pedro", %{
        request_id: req(),
        question: "Which supplier?",
        suggested_area: "projects"
      })

    hang!(w, entity, gap)

    {:ok, _} =
      GraphLink.run(w.d, "marta", %{
        request_id: req(),
        from: exclusive,
        to: unrelated,
        type: :depends_on
      })

    {:ok, _} = Search.run(w.d, "pedro", %{question: "Benimaclet settles invoices"})
    # a question nobody answers leaves a gap and a use that carry the name of the entity
    {:ok, _} =
      Search.run(w.d, "pedro", %{question: "What do we know about Residencial Benimaclet?"})

    {:ok, _} = Subscribe.run(w.d, "pedro", %{request_id: req(), target: %{claim: exclusive}})

    {:ok, _} =
      Send.run(
        w.d,
        "pedro",
        %{request_id: req(), to: "marta", claim_id: exclusive, text: "About Benimaclet"},
        @muse
      )

    {:ok, _} =
      Dispute.run(w.d, "pedro", %{
        request_id: req(),
        id: exclusive,
        type: :contradiction,
        against: unrelated,
        reason: "Benimaclet changed its terms"
      })

    pointer!(w, entity)

    tx = tx(w.d)
    :ok = w.d.questions.save(w.d.scope, exclusive, 1, @questions)

    :ok =
      w.d.pointers.put_link(tx, %PointerLink{
        pointer_id: "pointer_kept",
        from_type: :claim,
        from_id: exclusive,
        use_note: @claim_text
      })

    :ok =
      w.d.verdicts.save(w.d.scope, "hash-1", exclusive, 1, "model", %{score: 0.9, confidence: 0.8})

    :ok =
      w.d.guides.add_example(tx, "projects", %{
        kind: :approved,
        claim_text: @claim_text,
        excerpt: @claim_text
      })

    :ok = w.d.fragments.link(tx, exclusive, "fragment_1", @claim_text)

    :ok =
      w.d.gaps.save(tx, %Gap{
        id: "gap_proposed",
        question: "?",
        area: "projects",
        state: :proposed,
        proposal: exclusive
      })

    %{
      entity: entity,
      other: other,
      exclusive: exclusive,
      shared: shared,
      unrelated: unrelated,
      work: work,
      gap: gap
    }
  end

  # An approved pointer to the entity, with its contact and its vector.
  defp pointer!(w, entity) do
    {:ok, %{pointer_id: id}} =
      ProposePointer.run(w.d, "marta", %{
        request_id: req(),
        area: "projects",
        name: "Residencial Benimaclet",
        description: "Benimaclet SL",
        destination: entity,
        procedure: "Ask ana@benimaclet.example",
        contact: "ana@benimaclet.example"
      })

    {:ok, %{results: [%{ok: true}]}} =
      Decide.run(w.d, "marta", %{request_id: req(), ids: [id], action: :approve})

    id
  end

  defp rows_of(table),
    do: Repo.query!("SELECT t::text FROM knowledge.#{table} t").rows |> Enum.map(&hd/1)

  defp tables_mentioning(needles) do
    for table <- TenantGuard.tables(),
        Enum.any?(rows_of(table), fn row -> Enum.any?(needles, &String.contains?(row, &1)) end),
        do: table
  end

  defp delete!(w, id, opts \\ %{admin: true}) do
    {:ok, result} =
      Delete.run(
        w.d,
        "luis",
        %{request_id: req(), id: id, reason: "request 12 of the data subject"},
        opts
      )

    result
  end

  describe "the inventory" do
    test "EN21 every tenant table is classified, and none that is not one" do
      assert Enum.sort(Map.keys(EctoEntityPurge.inventory())) == Enum.sort(TenantGuard.tables())
    end

    test "EN21 every table that is purged, neutralized or unlinked says why" do
      for {table, {disposition, why}} <- EctoEntityPurge.inventory() do
        assert disposition in [:purged, :neutralized, :unlinked, :tombstone, :none], table
        assert String.length(why) > 10, table
      end
    end
  end

  test "EN21 a table of pointers with text cannot be left out of the purge" do
    for table <- TenantGuard.tables(), String.starts_with?(table, "pointer") do
      assert {disposition, _} = EctoEntityPurge.inventory()[table], table
      assert disposition in [:purged, :neutralized], table
    end
  end

  describe "the purge" do
    test "EN21 before the deletion the text is in every table the inventory purges, after it is in none",
         %{w: w} do
      ids = populate(w)
      texts = @needles ++ [ids.exclusive]
      before = tables_mentioning(texts ++ [ids.entity])

      # the inventory says which tables have to be there: a row in each of them carries the id or the text
      expected =
        for {table, {kind, _}} <- EctoEntityPurge.inventory(),
            kind in [:purged, :neutralized, :unlinked],
            do: table

      for table <- expected,
          table != "answer_verdicts",
          do: assert(table in before, "the scenario left nothing in #{table}")

      assert "answer_verdicts" in tables_mentioning([ids.exclusive])
      assert "gaps" in tables_mentioning([ids.exclusive])
      assert "gaps" in tables_mentioning(["Residencial Benimaclet"])
      assert "usage_log" in tables_mentioning(["What do we know about Residencial Benimaclet"])

      # the reported gap is indexed (kind gap); the predicted one may be too: whichever is deleted leaves no row
      predicted_before = for g <- w.d.gaps.list(w.d.scope, %{}), g.kind == :predicted, do: g.id
      assert predicted_before != []
      assert "vector_index" in tables_mentioning(predicted_before)

      result = delete!(w, ids.entity)
      assert result.deleted.claims == [ids.exclusive]

      for id <- result.deleted.gaps, table <- ["vector_index", "lexical_index"] do
        refute Enum.any?(rows_of(table), &String.contains?(&1, id)), table
      end

      assert [predicted] = result.deleted.gaps
      assert w.d.gaps.get(w.d.scope, predicted) == nil

      # the text of what was deleted is in no table, whichever its disposition
      assert tables_mentioning(@needles) == []

      # nor its ids, but in the three places that name the thing that was deleted and nothing else of it
      left =
        tables_mentioning([ids.exclusive, ids.entity]) --
          ["events", "entity_tombstones", "idempotency"]

      assert left == []
    end

    test "EN21 the events of the deleted streams keep their place with a payload with no text", %{
      w: w
    } do
      ids = populate(w)
      before = Repo.query!("SELECT count(*) FROM knowledge.events").rows

      delete!(w, ids.entity)

      streams = ["claim:#{ids.exclusive}", "entity:#{ids.entity}"]

      kept =
        Repo.query!(
          "SELECT type, data::text FROM knowledge.events WHERE stream = ANY($1) ORDER BY seq",
          [streams]
        ).rows

      assert Enum.any?(kept, fn [type, _] -> type == "ClaimPublished" end)
      assert Enum.any?(kept, fn [type, _] -> type == "EntityCreated" end)
      assert Enum.any?(kept, fn [type, _] -> type == "EntityDeleted" end)

      for [type, data] <- kept, type != "EntityDeleted" do
        assert data =~ ~s("purged": true), type
      end

      # the log keeps its length (two events more: the deletion and the retirement of the pointer), and the
      # other streams are not touched
      assert [[count]] = Repo.query!("SELECT count(*) FROM knowledge.events").rows
      assert count == hd(hd(before)) + 2

      untouched =
        Repo.query!(
          "SELECT data::text FROM knowledge.events WHERE stream = $1",
          ["claim:#{ids.unrelated}"]
        ).rows

      assert untouched != []
      assert Enum.all?(untouched, fn [data] -> not (data =~ "purged") end)
    end

    test "EN21 what is not exclusive stays: the shared claim, the unrelated one, the work and the gaps",
         %{w: w} do
      ids = populate(w)
      result = delete!(w, ids.entity)

      assert result.unlinked.claims == [ids.shared]
      assert result.unlinked.works == [ids.work]
      assert result.unlinked.gaps == [ids.gap]

      assert w.d.claims.get(w.d.scope, ids.shared)
      assert w.d.claims.get(w.d.scope, ids.unrelated)
      assert w.d.claims.get(w.d.scope, ids.exclusive) == nil
      assert w.d.work.get(w.d.scope, ids.work).links == []
      assert w.d.gaps.get(w.d.scope, ids.gap)
      assert %{state: :open, proposal: nil} = w.d.gaps.get(w.d.scope, "gap_proposed")
      # the claim that was in a dispute with the deleted one is back to what it was
      assert w.d.claims.get(w.d.scope, ids.unrelated).state == :active
      # the other entity keeps what hung on it
      assert [%{target_id: shared}] = w.d.entities.links(w.d.scope, ids.other)
      assert shared == ids.shared
    end

    test "EN21 the tombstone has no data of the entity", %{w: w} do
      ids = populate(w)
      delete!(w, ids.entity)

      tombstone = w.d.entities.get_tombstone(w.d.scope, ids.entity)
      assert tombstone.type == "cliente" and tombstone.area == "projects"
      assert tombstone.by == "luis" and tombstone.reason =~ "data subject"
      assert tombstone.deleted == %{redirections: 0, claims: 1, gaps: 1}
      assert tombstone.unlinked == %{claims: 1, works: 1, gaps: 1}

      [[row]] =
        Repo.query!("SELECT data::text FROM knowledge.entity_tombstones WHERE id = $1", [
          ids.entity
        ]).rows

      refute Enum.any?(@needles, &String.contains?(row, &1))
    end
  end
end
