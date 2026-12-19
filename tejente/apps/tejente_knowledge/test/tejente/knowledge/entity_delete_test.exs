defmodule Tejente.Knowledge.EntityDeleteTest do
  @moduledoc """
  EN20, EN22, EN23 (ADR-060, SPRINT-023): who deletes an entity, which claims go with it, what is unlinked,
  the tombstone and the answers afterwards. The purge of every table is in `EntityPurgeTest`, on Postgres.
  """
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Entities.Application.{
    Create,
    DeclareType,
    Delete,
    Get,
    Link,
    Merge,
    Search,
    Update
  }

  alias Tejente.Knowledge.Claims.Application.{Decide, Propose}
  alias Tejente.Knowledge.Disputes.Application.Dispute
  alias Tejente.Knowledge.Gaps.Application.ReportGap
  alias Tejente.Knowledge.History.Application.ListActivity
  alias Tejente.Knowledge.Search.Application.Search, as: ClaimSearch
  alias Tejente.Knowledge.Test.InMemory.OMap
  alias Tejente.Knowledge.Work.Application.Create, as: CreateWork

  @text "Benimaclet settles its invoices in 30 days."

  defp world(opts \\ []) do
    w = Tejente.Knowledge.Test.Fixture.setup(opts)

    {:ok, _} =
      DeclareType.run(w.d, "marta", %{
        request_id: req(),
        area: "projects",
        name: "cliente",
        kind: :generic
      })

    w
  end

  defp create!(w, fields \\ []) do
    {:ok, %{entity_id: id}} =
      Create.run(
        w.d,
        "marta",
        Map.merge(
          %{request_id: req(), area: "projects", type: "cliente", name: "Residencial Benimaclet"},
          Map.new(fields)
        )
      )

    id
  end

  defp hang!(w, entity, target),
    do: {:ok, _} = Link.run(w.d, "marta", %{request_id: req(), id: entity, target: target})

  defp delete(w, actor, id, fields \\ %{}, opts \\ %{}),
    do:
      Delete.run(
        w.d,
        actor,
        Map.merge(%{request_id: req(), id: id, reason: "the data subject asked for it"}, fields),
        opts
      )

  describe "who deletes" do
    test "EN20 the owner of the area deletes" do
      w = world()
      id = create!(w)
      assert {:ok, %{status: :deleted, entity_id: ^id}} = delete(w, "marta", id)
      assert w.d.entities.get(w.d.scope, id) == nil
    end

    test "EN20 an administrator of the network deletes, even if they own no area" do
      w = world()
      id = create!(w)
      assert {:ok, %{status: :deleted}} = delete(w, "pedro", id, %{}, %{admin: true})
    end

    test "EN20 whoever sees the entity and is neither the owner nor an administrator is refused" do
      w = world()
      id = create!(w)
      assert {:error, %{code: :forbidden}} = delete(w, "pedro", id)
      assert {:error, %{code: :forbidden}} = delete(w, "ana", id)
      assert w.d.entities.get(w.d.scope, id)
    end

    test "EN20 an entity of an area one cannot see does not exist for them, administrator or not" do
      areas =
        Enum.map(areas(), fn
          %{id: "projects"} = a -> %{a | policy: %{a.policy | default_visibility: "role:partner"}}
          a -> a
        end)

      w = world(areas: areas)
      id = create!(w)
      assert {:error, %{code: :not_found}} = delete(w, "eva", id, %{}, %{admin: true})

      assert {:error, %{code: :not_found}} =
               delete(w, "eva", "entity_missing", %{}, %{admin: true})
    end

    test "EN20 the reason is required" do
      w = world()
      id = create!(w)
      assert {:error, %{code: :invalid_input}} = delete(w, "marta", id, %{reason: "  "})
      assert {:error, %{code: :invalid_input}} = delete(w, "marta", id, %{reason: nil})
      assert w.d.entities.get(w.d.scope, id)
    end

    test "EN20 the reason goes through the forbidden data of the area" do
      w = world()

      {:ok, _} =
        DeclareType.run(w.d, "ana", %{
          request_id: req(),
          area: "building-solutions",
          name: "obra",
          kind: :generic
        })

      {:ok, %{entity_id: id}} =
        Create.run(w.d, "ana", %{
          request_id: req(),
          area: "building-solutions",
          type: "obra",
          name: "Torre Norte"
        })

      assert {:error, %{code: :forbidden_data}} =
               delete(w, "ana", id, %{reason: "asked by ana@example.com"})
    end

    test "EN20 repeating the requestId answers the same and deletes nothing more" do
      w = world()
      id = create!(w)
      other = create!(w, name: "Otro")
      request = req()
      assert {:ok, first} = delete(w, "marta", id, %{request_id: request})
      assert {:ok, ^first} = delete(w, "marta", id, %{request_id: request})
      assert w.d.entities.get(w.d.scope, other)
    end
  end

  describe "what the actor sees" do
    # `building-solutions` is seen only by its site manager (ana); marta owns `projects` and is not one
    defp hidden_world do
      areas =
        Enum.map(areas(), fn
          %{id: "building-solutions"} = a ->
            %{a | policy: %{a.policy | default_visibility: "role:site-manager"}}

          a ->
            a
        end)

      w = world(areas: areas)
      entity = create!(w)

      {:ok, %{claim_id: queued}} =
        Propose.run(
          w.d,
          "ana",
          cmd(area: "building-solutions", text: "Secret facade detail for Benimaclet.")
        )

      {:ok, _} = Decide.run(w.d, "ana", %{request_id: req(), ids: [queued], action: :approve})
      hidden = queued
      visible = active_claim(w, area: "projects", text: "Benimaclet pays at 30 days.")
      {:ok, _} = Link.run(w.d, "ana", %{request_id: req(), id: entity, target: hidden})
      hang!(w, entity, visible)
      {w, entity, hidden, visible}
    end

    test "EN20 an owner who sees every area of the claims that go deletes" do
      w = world()
      entity = create!(w)
      claim = active_claim(w, area: "projects", text: "Benimaclet pays at 30 days.")
      hang!(w, entity, claim)
      assert {:ok, %{deleted: %{claims: [^claim]}}} = delete(w, "marta", entity)
    end

    test "EN20 an owner who does not see an affected area is refused and nothing is deleted" do
      {w, entity, hidden, visible} = hidden_world()
      before = db(w)

      assert {:error, %{code: :forbidden, message: message}} = delete(w, "marta", entity)
      refute message =~ "building"
      refute message =~ hidden
      refute message =~ visible
      refute message =~ ~r/\d/

      assert w.d.entities.get(w.d.scope, entity)
      assert claim(w, hidden) && claim(w, visible)
      assert db(w).events == before.events
      assert w.d.entities.get_tombstone(w.d.scope, entity) == nil
    end

    test "EN20 an administrator deletes even what they do not see" do
      {w, entity, hidden, visible} = hidden_world()

      assert {:ok, %{deleted: %{claims: claims}}} =
               delete(w, "marta", entity, %{}, %{admin: true})

      assert Enum.sort(claims) == Enum.sort([hidden, visible])
      assert claim(w, hidden) == nil
    end
  end

  describe "what goes and what stays" do
    test "EN22 the claims that hang only on the entity are deleted, the shared ones are unlinked" do
      w = world()
      entity = create!(w)
      other = create!(w, name: "Otro Cliente")
      exclusive = active_claim(w, area: "projects", text: @text)
      shared = active_claim(w, area: "projects", text: "The zorbulon term is shared.")
      for target <- [exclusive, shared], do: hang!(w, entity, target)
      hang!(w, other, shared)

      assert {:ok, result} = delete(w, "marta", entity)
      assert result.deleted.claims == [exclusive]
      assert result.unlinked.claims == [shared]
      assert claim(w, exclusive) == nil
      assert claim(w, shared).state == :active
      assert [%{target_id: ^shared}] = w.d.entities.links(w.d.scope, other)
    end

    test "EN22 a claim of another area that hangs only on the entity is deleted too" do
      w = world()
      entity = create!(w)

      far =
        active_claim(w, area: "building-solutions", text: "Benimaclet wants a 12 cm insulation.")

      hang!(w, entity, far)
      assert {:ok, %{deleted: %{claims: [^far]}}} = delete(w, "marta", entity)
      assert claim(w, far) == nil
    end

    test "EN22 works and gaps are unlinked, not deleted, and a work loses its link to a deleted claim" do
      w = world()
      entity = create!(w)
      exclusive = active_claim(w, area: "projects", text: @text)
      hang!(w, entity, exclusive)

      {:ok, %{work_id: work}} =
        CreateWork.run(w.d, "marta", %{
          request_id: req(),
          area: "projects",
          title: "Review the contract",
          links: [%{type: :claim, id: exclusive}]
        })

      hang!(w, entity, work)

      assert {:ok, %{unlinked: %{works: [^work]}}} = delete(w, "marta", entity)
      assert %{title: "Review the contract", links: []} = w.d.work.get(w.d.scope, work)
    end

    test "EN22 the entities merged into it go with it, and what they were called by" do
      w = world()
      survivor = create!(w)
      absorbed = create!(w, name: "Benimaclet Residencial", external_id: "OLD-1")

      assert {:ok, _} =
               Merge.run(w.d, "marta", %{
                 request_id: req(),
                 from: absorbed,
                 into: survivor,
                 reason: "same"
               })

      assert {:ok, %{deleted: %{redirections: [^absorbed]}}} = delete(w, "marta", survivor)
      assert w.d.entities.get(w.d.scope, absorbed) == nil
      assert w.d.entities.list(w.d.scope, %{}) == []
    end

    test "EN22 the id of an entity that was merged is not deleted: the survivor is" do
      w = world()
      survivor = create!(w)
      absorbed = create!(w, name: "Benimaclet Residencial")

      {:ok, _} =
        Merge.run(w.d, "marta", %{
          request_id: req(),
          from: absorbed,
          into: survivor,
          reason: "same"
        })

      assert {:error, %{code: :entity_merged}} = delete(w, "marta", absorbed)
    end

    test "EN22 nobody finds the claim, the entity or its names afterwards" do
      w = world()
      entity = create!(w, aliases: ["Benimaclet SL"])
      exclusive = active_claim(w, area: "projects", text: @text)
      hang!(w, entity, exclusive)
      {:ok, _} = delete(w, "marta", entity)

      {:ok, found} = Search.run(w.d, "pedro", %{text: "Benimaclet"})
      assert found.entities == []
      assert {:ok, %{entities: []}} = Search.run(w.d, "pedro", %{alias: "Benimaclet SL"})

      {:ok, answer} =
        ClaimSearch.run(w.d, "pedro", %{question: "How soon does Benimaclet settle invoices?"})

      refute Map.has_key?(answer, :entities)
      assert Enum.all?(answer.results, &(&1.id != exclusive))
    end
  end

  describe "what the network captured by itself" do
    test "EN21 the gap a search predicted and the use that asked for the entity go; a gap a person reported stays" do
      w = world()
      id = create!(w, aliases: ["Benimaclet SL"])

      reported =
        ReportGap.run(w.d, "pedro", %{
          request_id: req(),
          question: "Who signs for Benimaclet SL?",
          suggested_area: "projects"
        })

      assert {:ok, %{gap_id: reported}} = reported
      hang!(w, id, reported)

      {:ok, _} =
        ClaimSearch.run(w.d, "pedro", %{question: "What do we know about Residencial Benimaclet?"})

      assert [predicted] = for(g <- OMap.values(db(w).gaps), g.kind == :predicted, do: g.id)

      assert Enum.any?(
               Tejente.Knowledge.Test.InMemory.UsageLog.entries(w.d.scope),
               &(&1.question =~ "Residencial")
             )

      assert {:ok, result} = delete(w, "marta", id)
      assert result.deleted.gaps == [predicted]
      assert result.unlinked.gaps == [reported]
      assert w.d.gaps.get(w.d.scope, predicted) == nil
      assert w.d.gaps.get(w.d.scope, reported)

      refute Enum.any?(
               Tejente.Knowledge.Test.InMemory.UsageLog.entries(w.d.scope),
               &(&1.question =~ "Residencial")
             )

      # its events keep their place, with no text
      assert [%{data: %{purged: true}}] =
               Enum.filter(db(w).events, &(&1.stream == "gap:#{predicted}"))
    end

    test "EN21 a name of less than three letters takes no question away" do
      w = world()
      id = create!(w, name: "Ab", aliases: [])
      {:ok, _} = ClaimSearch.run(w.d, "pedro", %{question: "What is Ab about?"})
      assert {:ok, %{deleted: %{gaps: []}}} = delete(w, "marta", id)
    end
  end

  describe "the log after a deletion" do
    test "EN21 the activity of the network still reads, with purged VersionApproved and DisputeOpened events" do
      w = world()
      entity = create!(w)

      wool =
        active_claim(w,
          area: "building-solutions",
          text: "Facade uses 8 cm of wool for Benimaclet."
        )

      hang!(w, entity, wool)

      # a change of the claim is approved (VersionApproved) and the claim is disputed (DisputeOpened)
      active_claim(w,
        area: "building-solutions",
        type: :change,
        about: wool,
        text: "Facade uses 12 cm of wool for Benimaclet."
      )

      {:ok, _} =
        Dispute.run(w.d, "pedro", %{
          request_id: req(),
          id: wool,
          type: :doubtful,
          reason: "Is it still so?"
        })

      types = Enum.map(db(w).events, & &1.type)
      assert "VersionApproved" in types and "DisputeOpened" in types

      assert {:ok, _} = delete(w, "marta", entity)

      assert Enum.any?(
               db(w).events,
               &(&1.type == "VersionApproved" and &1.data == %{purged: true})
             )

      assert {:ok, %{items: items}} =
               ListActivity.run(w.d, "marta", %{scope: :network, period: 30, limit: 20})

      assert is_list(items)
      refute inspect(items) =~ wool
    end
  end

  describe "the card" do
    test "EN23 the card already carries the field of pointers, empty until the next work" do
      w = world()
      id = create!(w)
      assert {:ok, %{pointers: []}} = Get.run(w.d, "pedro", %{id: id})
    end
  end

  describe "the tombstone" do
    test "EN23 get answers gone with the tombstone, and nothing of the entity" do
      w = world()
      id = create!(w, aliases: ["Benimaclet SL"], external_id: "CLI-0042")
      {:ok, _} = delete(w, "marta", id, %{reason: "request 12"})

      assert {:error, %{code: :gone, details: %{tombstone: tombstone}}} =
               Get.run(w.d, "pedro", %{id: id})

      assert %{id: ^id, type: "cliente", area: "projects", by: "marta", reason: "request 12"} =
               tombstone

      assert tombstone.deleted == %{redirections: 0, claims: 0, gaps: 0}

      assert Map.keys(tombstone) |> Enum.sort() == [
               :area,
               :at,
               :by,
               :deleted,
               :id,
               :reason,
               :type,
               :unlinked
             ]

      refute inspect(tombstone) =~ "Benimaclet"
      refute inspect(tombstone) =~ "CLI-0042"
    end

    test "EN23 whoever does not see the area gets not_found, as for an entity that never existed" do
      areas =
        Enum.map(areas(), fn
          %{id: "projects"} = a -> %{a | policy: %{a.policy | default_visibility: "role:partner"}}
          a -> a
        end)

      w = world(areas: areas)
      id = create!(w)
      {:ok, _} = delete(w, "marta", id)
      assert {:error, %{code: :not_found}} = Get.run(w.d, "eva", %{id: id})
      assert {:error, %{code: :gone}} = Get.run(w.d, "marta", %{id: id})
    end

    test "EN23 an entity that was deleted cannot be changed or deleted again" do
      w = world()
      id = create!(w)
      {:ok, _} = delete(w, "marta", id)
      assert {:error, %{code: :gone}} = delete(w, "marta", id)

      assert {:error, %{code: :gone}} =
               Update.run(w.d, "marta", %{request_id: req(), id: id, name: "X"})
    end

    test "EN23 the event says what was deleted, with counts and no text" do
      w = world()
      id = create!(w, aliases: ["Benimaclet SL"])
      {:ok, _} = delete(w, "marta", id, %{reason: "request 12"})

      events = db(w).events |> Enum.filter(&(&1.stream == "entity:#{id}"))
      assert Enum.map(events, & &1.type) == ["EntityCreated", "EntityDeleted"]
      [created, deleted] = events
      assert created.data == %{purged: true}
      assert %{reason: "request 12", deleted: %{claims: 0}} = deleted.data
      refute inspect(events) =~ "Benimaclet"
    end

    test "EN23 an entity can be created again with the same name and identifier afterwards" do
      w = world()
      id = create!(w, external_id: "CLI-0042")
      {:ok, _} = delete(w, "marta", id)
      assert again = create!(w, external_id: "CLI-0042")
      assert again != id
    end
  end
end
