defmodule Tejente.Knowledge.EntitiesTest do
  @moduledoc "EN1–EN9 (plan 2026-12-17-entities): light entities, typed by the owner of the area, in a world the test creates."
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Entities.Application.{
    Create,
    DeclareType,
    Get,
    ListTypes,
    RetireType,
    Search,
    Update
  }

  defp world(opts \\ []), do: Tejente.Knowledge.Test.Fixture.setup(opts)

  defp declare(w, actor, fields) do
    DeclareType.run(
      w.d,
      actor,
      Map.merge(
        %{request_id: req(), area: "projects", name: "cliente", kind: :generic},
        Map.new(fields)
      )
    )
  end

  # `projects` is owned by marta; the type «cliente» exists there
  defp world_with_type(opts \\ []) do
    w = world(opts)
    {:ok, _} = declare(w, "marta", %{})
    w
  end

  defp create(w, actor, fields, opts \\ %{}) do
    cmd =
      Map.merge(
        %{request_id: req(), area: "projects", type: "cliente", name: "Residencial Benimaclet"},
        Map.new(fields)
      )

    Create.run(w.d, actor, cmd, opts)
  end

  defp create!(w, actor, fields \\ [], opts \\ %{}) do
    {:ok, %{entity_id: id}} = create(w, actor, fields, opts)
    id
  end

  defp update(w, actor, id, fields, opts \\ %{}),
    do: Update.run(w.d, actor, Map.merge(%{request_id: req(), id: id}, Map.new(fields)), opts)

  defp get(w, actor, id), do: Get.run(w.d, actor, %{id: id})

  defp search(w, actor, cmd \\ %{}) do
    {:ok, r} = Search.run(w.d, actor, cmd)
    r
  end

  describe "types" do
    test "EN1 the owner of the area declares a type; whoever only writes cannot, and the error says so" do
      w = world()

      assert {:ok, %{area: "projects", name: "cliente", kind: :generic}} =
               declare(w, "marta", %{description: "Quien paga"})

      assert {:error, %{code: :forbidden, message: message}} =
               declare(w, "pedro", %{name: "otro"})

      assert message =~ "owner"

      assert {:ok, %{types: [%{name: "cliente", description: "Quien paga", entities: 0}]}} =
               ListTypes.run(w.d, "pedro", %{area: "projects"})
    end

    test "EN1 a name is declared once per area ignoring case; the kind is one of four" do
      w = world_with_type()
      assert {:error, %{code: :type_exists}} = declare(w, "marta", %{name: " CLIENTE "})

      assert {:error, %{code: :invalid_input}} =
               declare(w, "marta", %{name: "robot", kind: :robot})

      assert {:error, %{code: :invalid_input}} = declare(w, "marta", %{name: " "})
    end

    test "EN1 declaring repeats safely with the same request" do
      w = world()
      cmd = %{request_id: req(), area: "projects", name: "cliente", kind: :generic}
      assert {:ok, first} = DeclareType.run(w.d, "marta", cmd)
      assert {:ok, ^first} = DeclareType.run(w.d, "marta", cmd)
      assert {:ok, %{types: [_]}} = ListTypes.run(w.d, "marta")
    end

    test "EN1 types belong to their area: another area does not have them" do
      w = world_with_type()

      assert {:error, %{code: :unknown_type, message: message}} =
               create(w, "ana", %{area: "building-solutions"})

      assert message =~ "owner"
      assert {:ok, %{types: []}} = ListTypes.run(w.d, "ana", %{area: "building-solutions"})
    end

    test "EN1 a type with entities is not retired, one without is" do
      w = world_with_type()
      {:ok, _} = declare(w, "marta", %{name: "sistema", kind: :system})
      create!(w, "pedro")

      assert {:error, %{code: :type_in_use, message: message}} =
               RetireType.run(w.d, "marta", %{
                 request_id: req(),
                 area: "projects",
                 name: "cliente"
               })

      assert message =~ "1"

      assert {:ok, %{name: "sistema"}} =
               RetireType.run(w.d, "marta", %{
                 request_id: req(),
                 area: "projects",
                 name: "Sistema"
               })

      assert {:error, %{code: :forbidden}} =
               RetireType.run(w.d, "pedro", %{
                 request_id: req(),
                 area: "projects",
                 name: "cliente"
               })

      assert {:ok, %{types: [%{name: "cliente", entities: 1}]}} = ListTypes.run(w.d, "pedro")
    end

    test "EN1 a type can be retired once its entities left; creating in a retired type is refused" do
      w = world()
      {:ok, _} = declare(w, "marta", %{name: "proveedor"})

      assert {:ok, _} =
               RetireType.run(w.d, "marta", %{
                 request_id: req(),
                 area: "projects",
                 name: "proveedor"
               })

      assert {:error, %{code: :unknown_type}} = create(w, "pedro", %{type: "proveedor"})

      assert {:error, %{code: :unknown_type}} =
               RetireType.run(w.d, "marta", %{
                 request_id: req(),
                 area: "projects",
                 name: "proveedor"
               })
    end
  end

  describe "creating and updating" do
    test "EN2 whoever writes in the area creates and updates without approval, and the history says who and when" do
      w = world_with_type(now: ~U[2026-12-17 10:00:00Z])

      assert {:ok, %{entity_id: id}} =
               create(w, "pedro", %{
                 aliases: ["Benimaclet", "Res. Benimaclet"],
                 external_id: "CLI-0042"
               })

      assert {:ok, entity} = get(w, "pedro", id)

      assert %{
               type: "cliente",
               kind: :generic,
               name: "Residencial Benimaclet",
               aliases: ["Benimaclet", "Res. Benimaclet"],
               external_id: "CLI-0042",
               author: "pedro"
             } = entity

      assert [%{kind: :created, by: "pedro", at: created_at}] = entity.history

      Tejente.Knowledge.Test.InMemory.Clock.advance_days(w.env, 1)

      assert {:ok, %{changed: [:aliases, :external_id]}} =
               update(w, "marta", id, %{
                 aliases: ["Benimaclet", "Res. Benimaclet", "Benimaclet Norte"],
                 external_id: "CLI-0043",
                 reason: "el CRM lo renumeró"
               })

      assert {:ok, %{history: [_, change]}} = get(w, "pedro", id)
      assert %{kind: :edited, by: "marta", reason: "el CRM lo renumeró"} = change
      assert DateTime.compare(change.at, created_at) == :gt
      assert change.detail.changes.external_id == %{from: "CLI-0042", to: "CLI-0043"}
    end

    test "EN2 the same request answers the same and writes once" do
      w = world_with_type()
      cmd = %{request_id: req(), area: "projects", type: "cliente", name: "Una vez"}
      {:ok, first} = Create.run(w.d, "pedro", cmd)
      assert {:ok, ^first} = Create.run(w.d, "pedro", cmd)
      assert %{total: 1} = search(w, "pedro")

      upd = %{request_id: req(), id: first.entity_id, name: "Dos veces"}
      assert {:ok, %{changed: [:name]} = once} = Update.run(w.d, "pedro", upd)
      assert {:ok, ^once} = Update.run(w.d, "pedro", upd)
      assert {:ok, %{history: [_, _]}} = get(w, "pedro", first.entity_id)
    end

    test "EN2 creating and updating emit their events; changing nothing writes nothing" do
      w = world_with_type()
      id = create!(w, "pedro")
      assert {:ok, %{changed: []}} = update(w, "pedro", id, %{name: "Residencial Benimaclet"})
      assert {:ok, %{changed: [:name]}} = update(w, "pedro", id, %{name: "Otro"})
      types = event_types(w)
      assert "EntityTypeDeclared" in types and "EntityCreated" in types
      assert Enum.count(types, &(&1 == "EntityUpdated")) == 1
      assert {:ok, %{history: [_, _]}} = get(w, "pedro", id)
    end

    test "EN3 a name is required, a responsible must be a member, input errors name the field" do
      w = world_with_type()
      assert {:error, %{code: :invalid_input, message: m}} = create(w, "pedro", %{name: " "})
      assert m =~ "name"
      assert {:error, %{code: :unknown_member}} = create(w, "pedro", %{responsible: "nobody"})

      assert {:error, %{code: :invalid_input, message: m}} =
               create(w, "pedro", %{aliases: for(n <- 1..11, do: "a#{n}")})

      assert m =~ "aliases"

      id = create!(w, "pedro", %{responsible: "ana"})
      assert {:ok, %{responsible: "ana"}} = get(w, "pedro", id)
      assert {:ok, %{changed: [:responsible]}} = update(w, "pedro", id, %{responsible: ""})
      assert {:ok, %{responsible: nil}} = get(w, "pedro", id)
    end

    test "EN4 a second client with the same external identifier is refused in the same area; in another it is accepted" do
      w = world_with_type()
      {:ok, _} = declare(w, "ana", %{area: "building-solutions"})
      {:ok, _} = declare(w, "marta", %{name: "proveedor"})

      create!(w, "pedro", %{external_id: "CLI-1"})

      assert {:error, %{code: :duplicate_external_id, message: m}} =
               create(w, "pedro", %{name: "Otro", external_id: "CLI-1"})

      assert m =~ "CLI-1"

      # another area, and another type of the same area
      assert {:ok, _} = create(w, "ana", %{area: "building-solutions", external_id: "CLI-1"})
      assert {:ok, _} = create(w, "pedro", %{type: "proveedor", external_id: "CLI-1"})

      # updating into a taken identifier is refused too, into its own is not
      other = create!(w, "pedro", %{name: "Otro", external_id: "CLI-2"})

      assert {:error, %{code: :duplicate_external_id}} =
               update(w, "pedro", other, %{external_id: "CLI-1"})

      assert {:ok, %{changed: []}} = update(w, "pedro", other, %{external_id: "CLI-2"})
    end

    test "EN5 a person points at a member and a document at custody; a missing one is refused" do
      w = world_with_type()
      {:ok, _} = declare(w, "marta", %{name: "persona", kind: :person})
      {:ok, _} = declare(w, "marta", %{name: "documento", kind: :document})

      assert {:ok, %{entity_id: id}} =
               create(w, "pedro", %{
                 type: "persona",
                 name: "Ana",
                 person_kind: :member,
                 member_id: "ana"
               })

      assert {:ok, %{kind: :person, person_kind: :member, member_id: "ana"} = person} =
               get(w, "pedro", id)

      refute Map.has_key?(person, :webhook_url)

      assert {:error, %{code: :unknown_member}} =
               create(w, "pedro", %{
                 type: "persona",
                 name: "X",
                 person_kind: :member,
                 member_id: "nobody"
               })

      assert {:ok, _} =
               create(w, "pedro", %{type: "persona", name: "Luis", person_kind: :external})

      assert {:error, %{code: :invalid_input, message: m}} =
               create(w, "pedro", %{type: "persona", name: "Y"})

      assert m =~ "person_kind"

      assert {:error, %{code: :document_not_found}} =
               create(w, "pedro", %{
                 type: "documento",
                 name: "Plano",
                 document_kind: :custody,
                 document_id: "document_nope"
               })

      assert {:ok, _} =
               create(w, "pedro", %{type: "documento", name: "Plano", document_kind: :external})
    end

    test "EN5 a field of another kind is refused" do
      w = world_with_type()

      assert {:error, %{code: :invalid_input, message: m}} =
               create(w, "pedro", %{person_kind: :external})

      assert m =~ "person_kind"
    end
  end

  describe "the connection of a system" do
    @address "https://crm.example.com/secret-path"

    defp world_with_system do
      w = world_with_type()
      {:ok, _} = declare(w, "marta", %{name: "sistema", kind: :system})
      w
    end

    defp system!(w), do: create!(w, "marta", %{type: "sistema", name: "CRM"})

    # what the release before stored on a system, history included
    defp connect!(w, id) do
      stored = w.d.entities.get(w.d.scope, id)
      at = stored.created_at

      edited = %{
        at: at,
        by: "marta",
        kind: :edited,
        reason: "conectado",
        detail: %{
          fields: [:webhook_url, :trusted],
          changes: %{webhook_url: %{changed: true}, trusted: %{from: false, to: true}}
        }
      }

      revoked = %{
        edited
        | detail: %{
            fields: [:type, :trusted],
            trust_revoked: true,
            changes: %{
              type: %{from: "a", to: "sistema"},
              trusted: %{from: true, to: false}
            }
          }
      }

      entity = %{
        stored
        | webhook_url: @address,
          trusted: true,
          history: stored.history ++ [edited, revoked]
      }

      w.d.uow.in_area(w.d.scope, entity.area, fn tx -> :ok = w.d.entities.save(tx, entity) end)
    end

    defp kept(w, id) do
      entity = w.d.entities.get(w.d.scope, id)
      {entity.webhook_url, entity.trusted}
    end

    test "EN6 create and update with either field, whatever its value, are refused and write nothing" do
      w = world_with_system()
      id = system!(w)
      connect!(w, id)
      {:ok, before} = get(w, "pedro", id)
      events = event_types(w)

      for field <- [:webhook_url, :trusted], value <- [@address, "", true, false, nil] do
        sent = %{field => value}

        for answer <- [
              create(w, "pedro", Map.merge(%{type: "sistema", name: "ERP"}, sent)),
              create(w, "pedro", Map.merge(%{type: "sistema", name: "ERP", dry_run: true}, sent)),
              update(w, "marta", id, Map.put(sent, :name, "Otro")),
              update(w, "marta", "entity_missing", sent)
            ] do
          assert {:error, %{code: :invalid_input, message: message}} = answer
          assert message =~ "Settings > External systems"
          assert message =~ "administrator"
        end
      end

      assert {:ok, ^before} = get(w, "pedro", id)
      assert event_types(w) == events
      assert %{total: 1} = search(w, "pedro", %{type: "sistema"})
    end

    test "EN6 get, search and the history show no address and no trust of a system that had them" do
      w = world_with_system()
      id = system!(w)
      connect!(w, id)

      assert {:ok, %{history: history} = entity} = get(w, "pedro", id)
      shown = inspect({entity, search(w, "pedro")}, limit: :infinity, printable_limit: :infinity)

      refute shown =~ "secret-path"
      refute shown =~ "webhook"
      refute shown =~ "trust"
      # who, when and why stay
      assert Enum.map(history, & &1.reason) == [nil, "conectado", "conectado"]
    end

    test "EN34 a system with a stored address changes type like any other and keeps it stored" do
      w = world_with_system()
      id = system!(w)
      connect!(w, id)

      assert {:ok, %{changed: [:name]}} = update(w, "pedro", id, %{name: "CRM nuevo"})
      assert kept(w, id) == {@address, true}

      assert {:ok, %{changed: [:type]}} = update(w, "pedro", id, %{type: "cliente"})
      assert kept(w, id) == {@address, true}
      assert {:ok, %{kind: :generic}} = get(w, "pedro", id)
    end
  end

  describe "forbidden data" do
    test "EN7 a name, an alias or an identifier with what the area does not keep is refused, saying the class" do
      w = world()
      {:ok, _} = declare(w, "ana", %{area: "building-solutions"})
      in_area = %{area: "building-solutions"}

      for field <- [
            %{name: "laura@example.com"},
            %{aliases: ["Cliente", "laura@example.com"]},
            %{external_id: "laura@example.com"}
          ] do
        assert {:error, %{code: :forbidden_data, message: m}} =
                 create(w, "ana", Map.merge(in_area, field))

        assert m =~ "email"
      end

      assert %{total: 0} = search(w, "ana")

      id = create!(w, "ana", Map.put(in_area, :name, "Cliente"))

      assert {:error, %{code: :forbidden_data}} =
               update(w, "ana", id, %{aliases: ["laura@example.com"]})

      assert {:error, %{code: :forbidden_data}} = update(w, "ana", id, %{name: "x@y.es"})
    end
  end

  describe "search" do
    defp populated do
      w = world_with_type()
      {:ok, _} = declare(w, "marta", %{name: "proyecto"})
      {:ok, _} = declare(w, "ana", %{area: "building-solutions"})

      create!(w, "pedro", %{
        name: "Residencial Benimaclet",
        aliases: ["Benimáclet", "Res. B"],
        external_id: "CLI-0042"
      })

      create!(w, "pedro", %{name: "Torre Norte", external_id: "CLI-0043"})
      create!(w, "pedro", %{type: "proyecto", name: "Benimaclet fase 2", external_id: "PRJ-1"})

      create!(w, "ana", %{
        area: "building-solutions",
        name: "Cliente de obra",
        aliases: ["Benimaclet"]
      })

      w
    end

    test "EN8 finds by alias, by exact external identifier, by name and by words" do
      w = populated()

      assert %{total: 1, entities: [%{name: "Residencial Benimaclet"}]} =
               search(w, "pedro", %{alias: "benimaclet", area: "projects"})

      assert %{total: 1, entities: [%{name: "Residencial Benimaclet"}]} =
               search(w, "pedro", %{alias: "Res. B"})

      assert %{total: 1, entities: [%{external_id: "CLI-0043"}]} =
               search(w, "pedro", %{external_id: "CLI-0043"})

      assert %{total: 0} = search(w, "pedro", %{external_id: "cli-0043"})
      assert %{total: 0} = search(w, "pedro", %{external_id: "CLI-004"})

      assert %{total: 1, entities: [%{name: "Torre Norte"}]} =
               search(w, "pedro", %{name: "TORRE norte"})

      assert %{total: 3} = search(w, "pedro", %{text: "benimaclet"})
      assert %{total: 1} = search(w, "pedro", %{text: "benimaclet fase"})
      assert %{total: 1} = search(w, "pedro", %{text: "cli 0042"})
      assert %{total: 4} = search(w, "pedro")
    end

    test "EN8 respects area and type" do
      w = populated()

      assert %{total: 1, entities: [%{area: "building-solutions"}]} =
               search(w, "pedro", %{area: "building-solutions", text: "benimaclet"})

      assert %{total: 1, entities: [%{type: "proyecto"}]} =
               search(w, "pedro", %{type: "Proyecto", text: "benimaclet"})

      assert %{total: 2} = search(w, "pedro", %{areas: ["projects"], type: "cliente"})
      assert %{total: 0} = search(w, "pedro", %{type: "sistema"})
    end

    test "PG1 PG2 entity search takes up to 100, 20 by default, and walks them all" do
      w = world_with_type()
      for n <- 1..101, do: create!(w, "pedro", %{name: "Cliente #{1000 + n}"})

      assert length(search(w, "pedro").entities) == 20
      first = search(w, "pedro", %{limit: 100})
      assert %{total: 101, next_cursor: cursor} = first
      assert length(first.entities) == 100
      rest = search(w, "pedro", %{limit: 100, cursor: cursor})
      assert rest.next_cursor == nil
      assert length(Enum.uniq_by(first.entities ++ rest.entities, & &1.id)) == 101

      for bad <- [0, 101] do
        assert {:error, %{code: :invalid_input, message: "limit must be between 1 and 100"}} =
                 Search.run(w.d, "pedro", %{limit: bad})
      end
    end

    test "EN8 pages with nextCursor and total, without repeating or hiding any" do
      w = world_with_type()

      for n <- 1..25,
          do: create!(w, "pedro", %{name: "Cliente #{String.pad_leading("#{n}", 2, "0")}"})

      first = search(w, "pedro", %{limit: 10})
      assert %{total: 25, next_cursor: c1} = first
      assert length(first.entities) == 10

      # one created between pages changes nothing for what is behind the cursor
      create!(w, "pedro", %{name: "Aaa antes de todos"})
      second = search(w, "pedro", %{limit: 10, cursor: c1})
      assert %{next_cursor: c2} = second

      third = search(w, "pedro", %{limit: 10, cursor: c2})
      assert third.next_cursor == nil

      names = Enum.map(first.entities ++ second.entities ++ third.entities, & &1.name)
      assert names == Enum.uniq(names)
      assert length(names) == 25
      assert {:error, %{code: :invalid_cursor}} = Search.run(w.d, "pedro", %{cursor: "nope"})
    end
  end

  describe "who sees what" do
    defp hidden_world do
      areas =
        Enum.map(areas(), fn
          %{id: "projects"} = a -> %{a | policy: %{a.policy | default_visibility: "role:partner"}}
          a -> a
        end)

      w = world(areas: areas)
      {:ok, _} = declare(w, "marta", %{})
      w
    end

    test "EN9 whoever cannot see the area gets the same not_found as for a missing entity, and nothing in search" do
      w = hidden_world()
      id = create!(w, "marta", %{external_id: "CLI-1"})

      assert {:ok, %{id: ^id}} = get(w, "marta", id)
      assert {:error, %{code: :not_found, message: seen}} = get(w, "pedro", id)
      assert {:error, %{code: :not_found, message: missing}} = get(w, "pedro", "entity_missing")
      assert String.replace(seen, id, "X") == String.replace(missing, "entity_missing", "X")

      assert %{total: 0, entities: []} = search(w, "pedro", %{external_id: "CLI-1"})
      assert %{total: 0} = search(w, "pedro", %{text: "benimaclet"})
      assert %{total: 1} = search(w, "marta")

      # naming the area is the same answer as naming one that does not exist
      assert {:error, %{code: :area_not_found}} = Search.run(w.d, "pedro", %{area: "projects"})
      assert {:error, %{code: :area_not_found}} = Search.run(w.d, "pedro", %{area: "nope"})
      assert {:error, %{code: :area_not_found}} = create(w, "pedro", %{})
      assert {:error, %{code: :area_not_found}} = ListTypes.run(w.d, "pedro", %{area: "projects"})
      assert {:error, %{code: :area_not_found}} = declare(w, "pedro", %{name: "x"})
      assert {:error, %{code: :not_found}} = update(w, "pedro", id, %{name: "x"})
      assert {:ok, %{types: []}} = ListTypes.run(w.d, "pedro")
    end

    test "EN2 a suspended network accepts reads only" do
      w = world_with_type()
      id = create!(w, "pedro")
      Tejente.Knowledge.Test.InMemory.NetworkStatus.record(w.d.scope, :suspended)

      assert {:error, %{code: :network_suspended}} = create(w, "pedro", %{name: "Otro"})
      assert {:error, %{code: :network_suspended}} = update(w, "pedro", id, %{name: "Otro"})
      assert {:error, %{code: :network_suspended}} = declare(w, "marta", %{name: "nuevo"})
      assert {:ok, %{id: ^id}} = get(w, "pedro", id)
    end
  end
end
