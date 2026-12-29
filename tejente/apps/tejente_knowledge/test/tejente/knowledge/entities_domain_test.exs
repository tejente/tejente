defmodule Tejente.Knowledge.EntitiesDomainTest do
  @moduledoc "EN1, EN3, EN5, EN6 (ADR-060): the pure rules of an entity and of a type of entity."
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Entities.Domain.{Entity, EntityType}

  @at ~U[2026-12-17 10:00:00Z]
  @later ~U[2026-12-17 11:00:00Z]

  defp new(kind, fields \\ %{}) do
    {:ok, entity} =
      Entity.create(
        Map.merge(
          %{
            id: "entity_1",
            area: "projects",
            type: "type-of-#{kind}",
            kind: kind,
            name: "Residencial Benimaclet",
            author: "marta",
            at: @at
          },
          fields
        )
      )

    entity
  end

  defp edit(entity, changes, ctx \\ %{}),
    do: Entity.edit(entity, changes, Map.merge(%{by: "pedro", at: @later}, ctx))

  describe "types" do
    test "EN1 a type has a name, a kind and a description" do
      assert {:ok, %EntityType{name: "cliente", kind: :generic, description: "Quien paga"}} =
               EntityType.declare(%{
                 area: "projects",
                 name: "  cliente ",
                 kind: :generic,
                 description: " Quien paga ",
                 by: "marta",
                 at: @at
               })
    end

    test "EN1 a name is required and short; the kind is one of the four" do
      attrs = %{area: "projects", kind: :generic, by: "marta", at: @at}
      assert {:error, %{code: :invalid_input}} = EntityType.declare(Map.put(attrs, :name, "  "))

      assert {:error, %{code: :invalid_input}} =
               EntityType.declare(Map.put(attrs, :name, String.duplicate("x", 51)))

      assert {:error, %{code: :invalid_input, message: m}} =
               EntityType.declare(Map.merge(attrs, %{name: "x", kind: :robot}))

      assert m =~ "generic, system, person, document"
    end

    test "EN1 names are compared ignoring case and accents" do
      assert EntityType.key(" Cliénte ") == EntityType.key("cliente")
    end
  end

  describe "an entity" do
    test "EN3 keeps its name, aliases and external identifier, trimmed, with a first history entry" do
      entity =
        new(:generic, %{
          name: "  Residencial Benimaclet ",
          aliases: ["Benimaclet", " Res. Benimaclet "],
          external_id: " CLI-0042 ",
          reason: "alta"
        })

      assert %{
               name: "Residencial Benimaclet",
               aliases: ["Benimaclet", "Res. Benimaclet"],
               external_id: "CLI-0042",
               trusted: false
             } = entity

      assert [%{kind: :created, by: "marta", at: @at, reason: "alta"}] = entity.history
    end

    test "EN3 limits: a name is required and at most 200 characters, up to 10 aliases of at most 200" do
      base = %{id: "e", area: "a", type: "t", kind: :generic, author: "m", at: @at}
      assert {:error, %{code: :invalid_input}} = Entity.create(Map.put(base, :name, " "))

      assert {:error, %{code: :invalid_input, message: m}} =
               Entity.create(Map.put(base, :name, String.duplicate("x", 201)))

      assert m =~ "name"

      many = for n <- 1..11, do: "alias #{n}"

      assert {:error, %{code: :invalid_input, message: m}} =
               Entity.create(Map.merge(base, %{name: "x", aliases: many}))

      assert m =~ "aliases"

      assert {:error, %{message: m}} =
               Entity.create(Map.merge(base, %{name: "x", aliases: [String.duplicate("y", 201)]}))

      assert m =~ "aliases"

      assert {:error, %{message: m}} =
               Entity.create(
                 Map.merge(base, %{name: "x", external_id: String.duplicate("z", 201)})
               )

      assert m =~ "external_id"
    end

    test "EN3 an alias repeated, or the name again, is kept once" do
      entity =
        new(:generic, %{
          aliases: ["Benimaclet", "benimaclet", "BENIMÁCLET", "residencial benimaclet"]
        })

      assert entity.aliases == ["Benimaclet"]
    end

    test "EN3 names and aliases are found by folded words" do
      entity = new(:generic, %{aliases: ["Benimáclet Norte"], external_id: "CLI-0042"})
      assert Entity.called?(entity, Entity.fold("benimaclet norte"))
      assert Entity.called?(entity, Entity.fold("RESIDENCIAL BENIMACLET"))
      refute Entity.called?(entity, Entity.fold("benimaclet"))
      assert Entity.words?(entity, ["benimaclet", "norte", "cli", "0042"])
      refute Entity.words?(entity, ["valencia"])
    end
  end

  describe "the kinds" do
    test "EN5 a system has no fields of its own: an address and a trust given are not kept" do
      entity = new(:system, %{webhook_url: "https://crm.example.com/hook", trusted: true})
      assert %{kind: :system, webhook_url: nil, trusted: false} = entity
    end

    test "EN5 a person is a member (with its id) or external (without it), and has no contact data" do
      assert %{person_kind: :member, member_id: "ana"} =
               new(:person, %{person_kind: :member, member_id: "ana"})

      assert %{person_kind: :external, member_id: nil} = new(:person, %{person_kind: :external})

      base = %{id: "e", area: "a", type: "t", kind: :person, name: "Luis", author: "m", at: @at}
      assert {:error, %{message: m}} = Entity.create(base)
      assert m =~ "person_kind"
      assert {:error, %{message: m}} = Entity.create(Map.put(base, :person_kind, :member))
      assert m =~ "member_id"

      assert {:error, %{message: m}} =
               Entity.create(Map.merge(base, %{person_kind: :external, member_id: "ana"}))

      assert m =~ "member_id"
    end

    test "EN5 a document is in custody (with its id) or external" do
      assert %{document_kind: :custody, document_id: "doc_1"} =
               new(:document, %{document_kind: :custody, document_id: "doc_1"})

      assert %{document_kind: :external, document_id: nil} =
               new(:document, %{document_kind: :external})

      base = %{id: "e", area: "a", type: "t", kind: :document, name: "Plan", author: "m", at: @at}
      assert {:error, %{message: m}} = Entity.create(Map.put(base, :document_kind, :custody))
      assert m =~ "document_id"
    end

    test "EN5 a field of another kind is refused, naming it" do
      base = %{id: "e", area: "a", type: "t", name: "x", author: "m", at: @at}

      assert {:error, %{message: m}} =
               Entity.create(Map.merge(base, %{kind: :generic, member_id: "ana"}))

      assert m =~ "member_id"

      assert {:error, %{message: m}} =
               Entity.create(Map.merge(base, %{kind: :system, document_id: "doc_1"}))

      assert m =~ "document_id"
    end
  end

  describe "editing" do
    test "EN2 a change leaves who, when, what and why, and nothing changed writes nothing" do
      entity = new(:generic, %{aliases: ["Benimaclet"]})

      assert {:ok, {same, []}} = edit(entity, %{name: entity.name})
      assert same == entity

      assert {:ok, {edited, [:name, :aliases]}} =
               edit(entity, %{name: "Benimaclet II", aliases: ["Benimaclet", "B2"]}, %{
                 reason: "renombrado"
               })

      assert %{name: "Benimaclet II", aliases: ["Benimaclet", "B2"], updated_at: @later} = edited

      assert [_, %{kind: :edited, by: "pedro", at: @later, reason: "renombrado", detail: detail}] =
               edited.history

      assert detail.fields == [:name, :aliases]
      assert detail.changes.name == %{from: "Residencial Benimaclet", to: "Benimaclet II"}
    end

    test "EN2 an empty external identifier or responsible clears it" do
      entity = new(:generic, %{external_id: "CLI-1", responsible: "ana"})

      assert {:ok, {cleared, [:external_id, :responsible]}} =
               edit(entity, %{external_id: "", responsible: ""})

      assert %{external_id: nil, responsible: nil} = cleared
    end

    # what the release before stored on a system
    defp connected(entity \\ new(:system)),
      do: %{entity | webhook_url: "https://crm.example.com/secret-path", trusted: true}

    test "EN6 an edit neither changes nor erases the stored address and trust" do
      entity = connected()

      assert {:ok, {same, []}} =
               edit(entity, %{webhook_url: "https://other.example.com", trusted: false})

      assert same == entity

      assert {:ok, {renamed, [:name]}} = edit(entity, %{name: "CRM nuevo", trusted: false})
      assert %{webhook_url: "https://crm.example.com/secret-path", trusted: true} = renamed
    end

    test "EN6 a new type, of any kind, keeps what is stored and says nothing of it in the history" do
      entity = connected()

      for changes <- [
            %{type: "erp", kind: :system},
            %{type: "cliente", kind: :generic},
            %{type: "persona", kind: :person, person_kind: :external},
            %{type: "documento", kind: :document, document_kind: :external}
          ] do
        assert {:ok, {moved, changed}} = edit(entity, changes)
        assert %{webhook_url: "https://crm.example.com/secret-path", trusted: true} = moved
        assert :type in changed
        refute :webhook_url in changed or :trusted in changed
        refute inspect(List.last(moved.history)) =~ "trust"
      end

      # and a system that goes back to being one is still as it was stored
      {:ok, {generic, _}} = edit(entity, %{type: "cliente", kind: :generic})
      assert {:ok, {back, _}} = edit(generic, %{type: "erp", kind: :system})
      assert %{webhook_url: "https://crm.example.com/secret-path", trusted: true} = back
    end

    test "EN5 a person who becomes external drops the member it was" do
      entity = new(:person, %{person_kind: :member, member_id: "ana"})
      assert {:ok, {ext, _}} = edit(entity, %{person_kind: :external})
      assert %{person_kind: :external, member_id: nil} = ext
    end
  end
end
