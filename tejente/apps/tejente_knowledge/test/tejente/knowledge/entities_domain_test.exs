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
    test "EN5 a system keeps an address and is not trusted by default; the address is http or https" do
      entity = new(:system, %{webhook_url: "https://crm.example.com/hook", trust: true})
      assert %{webhook_url: "https://crm.example.com/hook", trusted: false} = entity

      assert {:error, %{message: m}} =
               Entity.create(%{
                 id: "e",
                 area: "a",
                 type: "t",
                 kind: :system,
                 name: "CRM",
                 author: "m",
                 at: @at,
                 trust: true,
                 webhook_url: "ftp://x"
               })

      assert m =~ "webhook_url"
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
      base = %{id: "e", area: "a", type: "t", name: "x", author: "m", at: @at, trust: true}

      assert {:error, %{message: m}} =
               Entity.create(Map.merge(base, %{kind: :generic, webhook_url: "https://x.example"}))

      assert m =~ "webhook_url"

      assert {:error, %{message: m}} =
               Entity.create(
                 Map.merge(base, %{kind: :person, person_kind: :external, trusted: true})
               )

      assert m =~ "trusted"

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

    test "EN6 who cannot trust sets neither trusted nor the address" do
      entity = new(:system, %{webhook_url: "https://crm.example.com/a", trust: true})

      assert {:error, %{code: :forbidden, message: m}} = edit(entity, %{trusted: true})
      assert m =~ "knowledge.entity.trust"

      assert {:error, %{code: :forbidden}} =
               edit(entity, %{webhook_url: "https://crm.example.com/b"})

      # saying what is already there asks nothing
      assert {:ok, {_, []}} =
               edit(entity, %{webhook_url: "https://crm.example.com/a", trusted: false})

      # the plain fields are free
      assert {:ok, {_, [:name]}} = edit(entity, %{name: "CRM nuevo"})
    end

    test "EN6 the administrator declares it trusted, and a new address or type switches it off" do
      entity = new(:system, %{webhook_url: "https://crm.example.com/a", trust: true})
      assert {:ok, {trusted, [:trusted]}} = edit(entity, %{trusted: true}, %{trust: true})
      assert trusted.trusted

      # an editor changing the type loses the trust, and is not refused for it
      assert {:ok, {retyped, changed}} =
               edit(trusted, %{type: "erp", kind: :system})

      assert :trusted in changed and :type in changed
      refute retyped.trusted
      assert [_, %{detail: %{trust_revoked: true}}] = Enum.drop(retyped.history, 1)

      # the administrator changing the address loses it too unless they say it again
      assert {:ok, {moved, _}} =
               edit(trusted, %{webhook_url: "https://crm.example.com/b"}, %{trust: true})

      refute moved.trusted
      assert moved.webhook_url == "https://crm.example.com/b"

      assert {:ok, {again, _}} =
               edit(trusted, %{webhook_url: "https://crm.example.com/b", trusted: true}, %{
                 trust: true
               })

      assert again.trusted
    end

    test "EN6 an editor cannot keep trusted through a new type or address by sending it again" do
      entity = new(:system, %{webhook_url: "https://crm.example.com/a", trust: true})
      {:ok, {trusted, _}} = edit(entity, %{trusted: true}, %{trust: true})

      assert {:error, %{code: :forbidden}} =
               edit(trusted, %{type: "erp", kind: :system, trusted: true})

      assert {:error, %{code: :forbidden}} =
               edit(trusted, %{webhook_url: "https://crm.example.com/b", trusted: true})

      # saying it while nothing else moves asks nothing
      assert {:ok, {_, []}} = edit(trusted, %{trusted: true})
    end

    test "EN6 the address is never written in the history, only that it changed" do
      entity = new(:system)

      assert {:ok, {edited, [:webhook_url]}} =
               edit(entity, %{webhook_url: "https://crm.example.com/secret-path"}, %{trust: true})

      assert [_, %{detail: %{changes: %{webhook_url: %{changed: true}}}}] = edited.history
      refute inspect(edited.history) =~ "secret-path"
    end

    test "EN6 moving to a type that is not a system drops trust, the address and the fields of the old kind" do
      entity = new(:system, %{webhook_url: "https://crm.example.com/a", trust: true})
      {:ok, {trusted, _}} = edit(entity, %{trusted: true}, %{trust: true})

      assert {:ok, {moved, changed}} =
               edit(trusted, %{type: "cliente", kind: :generic}, %{trust: true})

      assert %{kind: :generic, trusted: false, webhook_url: nil, type: "cliente"} = moved
      assert :webhook_url in changed and :trusted in changed

      assert {:ok, {person, _}} =
               edit(moved, %{type: "persona", kind: :person, person_kind: :external})

      assert %{kind: :person, person_kind: :external} = person
      # a person type needs its own fields
      assert {:error, %{message: m}} = edit(moved, %{type: "persona", kind: :person})
      assert m =~ "person_kind"
    end

    test "EN34 who cannot trust does not make a system lose its address with a new type" do
      entity = new(:system, %{webhook_url: "https://crm.example.com/secret-path", trust: true})
      {:ok, {trusted, _}} = edit(entity, %{trusted: true}, %{trust: true})

      for system <- [entity, trusted],
          changes <- [
            %{type: "cliente", kind: :generic},
            %{type: "persona", kind: :person, person_kind: :external},
            %{type: "documento", kind: :document, document_kind: :external},
            # nor by saying what the change does to the trust
            %{type: "cliente", kind: :generic, trusted: false}
          ] do
        assert {:error, %{code: :forbidden, message: message}} = edit(system, changes)
        assert message =~ "knowledge.entity.trust"
        assert message =~ "empty the address on the web"
        refute message =~ "secret-path"

        assert {:ok, {%{webhook_url: nil, trusted: false}, _}} =
                 edit(system, changes, %{trust: true})
      end
    end

    test "EN34 a system with no address changes type freely, and another system type keeps the address" do
      {:ok, {bare, _}} = edit(new(:system), %{trusted: true}, %{trust: true})

      assert {:ok, {%{kind: :generic, trusted: false}, _}} =
               edit(bare, %{type: "cliente", kind: :generic})

      address = "https://crm.example.com/a"
      entity = new(:system, %{webhook_url: address, trusted: true, trust: true})

      assert {:ok, {%{type: "erp", webhook_url: ^address, trusted: false}, _}} =
               edit(entity, %{type: "erp", kind: :system})
    end

    test "EN5 a person who becomes external drops the member it was" do
      entity = new(:person, %{person_kind: :member, member_id: "ana"})
      assert {:ok, {ext, _}} = edit(entity, %{person_kind: :external})
      assert %{person_kind: :external, member_id: nil} = ext
    end
  end
end
