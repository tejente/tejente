defmodule Tejente.Knowledge.EntityLinksDomainTest do
  @moduledoc "EN13–EN16 (ADR-060, SPRINT-022): the pure rules of links, similar names and merging entities."
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Entities.Domain.{Entity, EntityLink}

  @at ~U[2026-12-17 10:00:00Z]
  @later ~U[2026-12-17 11:00:00Z]

  defp new(id, name, fields \\ %{}) do
    {:ok, entity} =
      Entity.create(
        Map.merge(
          %{
            id: id,
            area: "projects",
            type: "cliente",
            kind: :generic,
            name: name,
            author: "marta",
            at: @at
          },
          fields
        )
      )

    entity
  end

  defp merge(into, from, ctx \\ %{}),
    do:
      Entity.merge(into, from, Map.merge(%{by: "marta", at: @later, reason: "es el mismo"}, ctx))

  describe "links" do
    test "EN13 an id names a claim, a work or a gap by its prefix; nothing else is a link" do
      assert {:ok, %{type: :claim, target_id: "claim_1"}} = EntityLink.build("claim_1")
      assert {:ok, %{type: :work, target_id: "work_9"}} = EntityLink.build("work_9")
      assert {:ok, %{type: :gap, target_id: "gap_2"}} = EntityLink.build("gap_2")
      assert {:error, message} = EntityLink.build("dispute_1")
      assert message =~ "claim"
      assert {:error, _} = EntityLink.build("claim_")
      assert {:error, _} = EntityLink.build(nil)
      assert {:error, _} = EntityLink.build("entity_1")
    end

    test "EN13 the union of two sets of links repeats none" do
      a = [%{type: :claim, target_id: "claim_1"}, %{type: :work, target_id: "work_1"}]
      b = [%{type: :work, target_id: "work_1"}, %{type: :gap, target_id: "gap_1"}]

      assert EntityLink.union(a, b) == [
               %{type: :claim, target_id: "claim_1"},
               %{type: :work, target_id: "work_1"},
               %{type: :gap, target_id: "gap_1"}
             ]
    end

    test "EN13 a link leaves a history entry with ids and no text" do
      entity = new("entity_1", "Benimaclet")

      linked =
        Entity.record(entity, :linked, %{type: :claim, target: "claim_1"}, %{
          by: "pedro",
          at: @later
        })

      assert %{kind: :linked, by: "pedro", detail: %{type: :claim, target: "claim_1"}} =
               List.last(linked.history)

      assert linked.updated_at == @later
    end
  end

  describe "names and similar" do
    test "EN15 an entity is called by its name, aliases and external identifier, folded" do
      e = new("entity_1", "Hospital La Fé", %{aliases: ["H. La Fe"], external_id: "CLI-0042"})
      assert Enum.sort(Entity.names(e)) == Enum.sort(["hospital la fe", "h la fe", "cli 0042"])
    end

    test "EN15 a merged entity is called nothing" do
      {:ok, {_survivor, absorbed}} = merge(new("entity_1", "A uno"), new("entity_2", "A dos"))
      assert Entity.names(absorbed) == []
    end

    test "EN15 an abbreviation, an accent or a punctuation mark do not make another name" do
      e = new("entity_1", "Hosp. La Fe")
      assert Entity.similar?(e, ["Hospital La Fe"])
      assert Entity.similar?(e, ["HOSPITAL LA FÉ"])
      assert Entity.similar?(e, ["Hosp La Fe (Valencia)"])
    end

    test "EN15 an alias that is the same is similar; the shorter name inside the longer one is too" do
      e = new("entity_1", "Residencial Benimaclet", %{aliases: ["Benimaclet"]})
      assert Entity.similar?(e, ["Benimaclet"])
      assert Entity.similar?(e, ["Residencial Benimaclet Norte"])
    end

    test "EN15 different things are not similar: another name, a number, a word too short" do
      e = new("entity_1", "Hospital La Fe")
      refute Entity.similar?(e, ["Hospital Clinico"])
      refute Entity.similar?(e, ["La"])
      refute Entity.similar?(new("entity_2", "Proyecto 1"), ["Proyecto 12"])
      refute Entity.similar?(e, [])
    end
  end

  describe "merge" do
    test "EN16 the survivor gains the aliases of the absorbed one and its name, without repeats" do
      into = new("entity_1", "Hospital La Fe", %{aliases: ["La Fe", "H. La Fe"]})
      from = new("entity_2", "Hosp. La Fe", %{aliases: ["la fé", "Hospital Universitario La Fe"]})

      assert {:ok, {survivor, _absorbed}} = merge(into, from)
      assert survivor.name == "Hospital La Fe"

      assert survivor.aliases ==
               ["La Fe", "H. La Fe", "Hosp. La Fe", "Hospital Universitario La Fe"]
    end

    test "EN16 the external identifier is kept, or taken from the one that has it" do
      assert {:ok, {%{external_id: "CLI-1"}, %{external_id: nil}}} =
               merge(new("entity_1", "Uno", %{external_id: "CLI-1"}), new("entity_2", "Dos"))

      assert {:ok, {%{external_id: "CLI-2"} = survivor, %{external_id: nil}}} =
               merge(new("entity_1", "Uno"), new("entity_2", "Dos", %{external_id: "CLI-2"}))

      assert %{detail: %{external_id_adopted: true}} = List.last(survivor.history)
    end

    test "EN16 two different external identifiers are not the same thing" do
      assert {:error, %{code: :external_id_conflict, message: message}} =
               merge(
                 new("entity_1", "Uno", %{external_id: "CLI-1"}),
                 new("entity_2", "Dos", %{external_id: "CLI-2"})
               )

      assert message =~ "CLI-1" and message =~ "CLI-2"
    end

    test "EN16 only the same area and type, never an entity with itself or one merged already" do
      into = new("entity_1", "Uno")

      assert {:error, %{code: :invalid_merge}} =
               merge(into, new("entity_2", "Dos", %{area: "regulations"}))

      assert {:error, %{code: :invalid_merge}} =
               merge(into, new("entity_2", "Dos", %{type: "proveedor"}))

      assert {:error, %{code: :invalid_input}} = merge(into, into)

      {:ok, {_survivor, absorbed}} = merge(into, new("entity_2", "Dos"))
      assert {:error, %{code: :entity_merged}} = merge(new("entity_3", "Tres"), absorbed)
      assert {:error, %{code: :entity_merged}} = merge(absorbed, new("entity_3", "Tres"))
    end

    test "EN16 the reason is required" do
      assert {:error, %{code: :invalid_input, message: message}} =
               merge(new("entity_1", "Uno"), new("entity_2", "Dos"), %{reason: "  "})

      assert message =~ "reason"
    end

    test "EN34 who cannot trust does not lose the address of the absorbed system" do
      system = &new(&1, &2, Map.merge(%{type: "sistema", kind: :system, trust: true}, &3))
      from = system.("entity_2", "CRM", %{webhook_url: "https://crm.example.com/secret-path"})

      for into <- [
            system.("entity_1", "CRM uno", %{}),
            system.("entity_1", "CRM uno", %{webhook_url: "https://crm.example.com/other"})
          ] do
        assert {:error, %{code: :forbidden, message: message}} = merge(into, from)
        assert message =~ "knowledge.entity.trust" and message =~ "on the web"
        refute message =~ "crm.example.com"

        # the administrator may, and the survivor keeps its own
        assert {:ok, {survivor, _}} = merge(into, from, %{trust: true})
        assert survivor.webhook_url == into.webhook_url
      end
    end

    test "EN34 a merge that loses no address asks for no permission" do
      system = &new(&1, &2, Map.merge(%{type: "sistema", kind: :system, trust: true}, &3))
      address = "https://crm.example.com/a"
      into = system.("entity_1", "CRM uno", %{webhook_url: address})

      for from <- [
            system.("entity_2", "CRM", %{}),
            system.("entity_2", "CRM", %{webhook_url: address})
          ] do
        assert {:ok, {%{webhook_url: ^address}, _}} = merge(into, from)
      end
    end

    test "EN16 a merge that would leave more than ten aliases is refused without losing any" do
      many = for n <- 1..6, do: "alias #{n}"
      other = for n <- 7..12, do: "alias #{n}"

      assert {:error, %{code: :invalid_input, message: message}} =
               merge(
                 new("entity_1", "Uno", %{aliases: many}),
                 new("entity_2", "Dos", %{aliases: other})
               )

      assert message =~ "aliases"
    end

    test "EN16 the history of the survivor carries both and cites the merge; the absorbed one points at it" do
      into = new("entity_1", "Hospital La Fe")
      from = new("entity_2", "Hosp. La Fe")
      {:ok, {survivor, absorbed}} = merge(into, from)

      assert [%{kind: :created}, %{kind: :created, entity: "entity_2"}, merged] = survivor.history

      assert %{
               kind: :merged,
               by: "marta",
               reason: "es el mismo",
               detail: %{absorbed: "entity_2", absorbed_name: "Hosp. La Fe"}
             } = merged

      assert absorbed.merged_into == "entity_1"
      assert Entity.merged?(absorbed)
      assert %{kind: :merged_into, detail: %{into: "entity_1"}} = List.last(absorbed.history)
    end
  end
end
