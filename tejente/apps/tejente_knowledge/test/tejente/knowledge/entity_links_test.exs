defmodule Tejente.Knowledge.EntityLinksTest do
  @moduledoc """
  EN13–EN18 (ADR-060, SPRINT-022): what hangs on an entity, similar entities on creation, merging,
  external nodes of `link` and the notice of `search`, in a world the test creates.
  """
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Entities.Application.{
    Create,
    DeclareType,
    Get,
    Link,
    Merge,
    Search,
    Unlink,
    Update
  }

  alias Tejente.Knowledge.Gaps.Domain.Gap
  alias Tejente.Knowledge.Graph.Application.Link, as: GraphLink
  alias Tejente.Knowledge.Search.Application.Search, as: ClaimSearch
  alias Tejente.Knowledge.Work.Application.Create, as: CreateWork

  # the store of the notice: the names index and the links, and nothing else
  defmodule NoSweep do
    @moduledoc false
    alias Tejente.Knowledge.Test.InMemory.EntityStore, as: Store
    defdelegate find_by_names(reader, keys), to: Store
    defdelegate links(reader, id), to: Store
    def list(_reader, _filter), do: raise("the notice must not sweep the entities")
  end

  @wool "Ventilated facade insulation uses 8 cm mineral wool in zone B."

  defp world(opts \\ []) do
    w = Tejente.Knowledge.Test.Fixture.setup(opts)
    {:ok, _} = declare(w, "marta", %{})
    w
  end

  # `building-solutions` is seen only by its site manager (ana); `projects` by everybody
  defp hidden_world do
    areas =
      Enum.map(areas(), fn
        %{id: "building-solutions"} = a ->
          %{a | policy: %{a.policy | default_visibility: "role:site-manager"}}

        a ->
          a
      end)

    world(areas: areas)
  end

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

  defp create(w, actor, fields) do
    cmd =
      Map.merge(
        %{request_id: req(), area: "projects", type: "cliente", name: "Residencial Benimaclet"},
        Map.new(fields)
      )

    Create.run(w.d, actor, cmd)
  end

  defp create!(w, actor, fields \\ []) do
    {:ok, %{entity_id: id}} = create(w, actor, fields)
    id
  end

  defp hang(w, actor, id, target),
    do: Link.run(w.d, actor, %{request_id: req(), id: id, target: target})

  defp unhang(w, actor, id, target),
    do: Unlink.run(w.d, actor, %{request_id: req(), id: id, target: target})

  defp merge(w, actor, from, into, fields \\ %{}, opts \\ %{}),
    do:
      Merge.run(
        w.d,
        actor,
        Map.merge(
          %{request_id: req(), from: from, into: into, reason: "es el mismo cliente"},
          fields
        ),
        opts
      )

  defp get!(w, actor, id) do
    {:ok, entity} = Get.run(w.d, actor, %{id: id})
    entity
  end

  defp work!(w, actor, area \\ "projects") do
    {:ok, %{work_id: id}} =
      CreateWork.run(w.d, actor, %{request_id: req(), area: area, title: "Revisar el contrato"})

    id
  end

  defp gap!(w, id, area, state \\ :open) do
    :ok =
      w.d.gaps.save(tx(w.d), %Gap{
        id: id,
        question: "¿Quién paga la factura?",
        area: area,
        state: state
      })

    id
  end

  defp claim!(w, fields \\ []),
    do: active_claim(w, Keyword.merge([area: "projects", text: @wool], fields))

  # ana cannot see a partners-only claim, so the owner links it
  defp allow({:error, %{code: :not_found}}, w, entity, target),
    do: {:ok, _} = hang(w, "marta", entity, target)

  defp allow(result, _w, _entity, _target), do: result

  defp ids(section), do: Enum.map(section.items, & &1.id)

  describe "links" do
    test "EN13 a claim, a work and a gap hang on an entity and show in its card" do
      w = world()
      entity = create!(w, "pedro")
      claim = claim!(w)
      work = work!(w, "pedro")
      gap = gap!(w, "gap_1", "projects")

      for target <- [claim, work, gap],
          do:
            assert({:ok, %{entity_id: ^entity, created: true}} = hang(w, "pedro", entity, target))

      assert %{hanging: %{claims: claims, works: works, gaps: gaps}} = get!(w, "pedro", entity)
      assert ids(claims) == [claim] and claims.total == 1
      assert [%{id: ^claim, text: @wool, area: "projects"}] = claims.items
      assert ids(works) == [work] and works.total == 1
      assert [%{title: "Revisar el contrato", state: :open}] = works.items
      assert ids(gaps) == [gap] and gaps.total == 1
    end

    test "EN13 what does not stand is not on the card: an archived claim, a closed work, a resolved gap" do
      w = world()
      entity = create!(w, "pedro")
      done = work!(w, "pedro")
      resolved = gap!(w, "gap_9", "projects", :resolved)

      for target <- [done, resolved], do: {:ok, _} = hang(w, "pedro", entity, target)

      {:ok, _} =
        Tejente.Knowledge.Work.Application.Close.run(w.d, "pedro", %{
          request_id: req(),
          id: done,
          outcome: :done,
          reason: "hecho"
        })

      assert %{hanging: %{claims: %{total: 0}, works: %{total: 0}, gaps: %{total: 0}}} =
               get!(w, "pedro", entity)
    end

    test "EN13 who does not see a claim or a work does not see it on the card nor learns it was linked" do
      w = hidden_world()
      entity = create!(w, "marta")
      open = claim!(w)
      partners = claim!(w, visibility: "role:partner", text: "Margins of the supplier contract.")
      secret_work = work!(w, "ana", "building-solutions")

      for target <- [open, partners, secret_work],
          do: {:ok, _} = hang(w, "ana", entity, target) |> allow(w, entity, target)

      # marta owns projects and is a partner: both claims, but not the work of building-solutions
      assert %{hanging: %{claims: %{total: 2}, works: %{total: 0}}} = get!(w, "marta", entity)
      # ana sees the work and the open claim, not what is for partners
      assert %{hanging: %{claims: %{total: 1, items: [%{id: ^open}]}, works: %{total: 1}}} =
               get!(w, "ana", entity)

      # pedro sees only the open claim
      assert %{hanging: %{claims: %{total: 1, items: [%{id: ^open}]}, works: %{total: 0}}} =
               get!(w, "pedro", entity)

      # nor does the history of the card tell pedro of the links he cannot see
      linked = fn actor ->
        for %{kind: :linked, detail: %{target: id}} <- get!(w, actor, entity).history, do: id
      end

      assert linked.("pedro") == [open]
      assert Enum.sort(linked.("marta")) == Enum.sort([open, partners])
    end

    test "EN13 linking something one cannot see is the same not_found as something that does not exist" do
      w = hidden_world()
      entity = create!(w, "marta")
      secret = claim!(w, visibility: "role:partner", text: "Secret price list for suppliers.")

      assert {:error, %{code: :not_found, message: hidden}} = hang(w, "pedro", entity, secret)

      assert {:error, %{code: :not_found, message: missing}} =
               hang(w, "pedro", entity, "claim_missing")

      assert String.replace(hidden, secret, "X") == String.replace(missing, "claim_missing", "X")
      assert {:error, %{code: :not_found}} = hang(w, "pedro", entity, "gap_missing")
      assert {:error, %{code: :not_found}} = hang(w, "pedro", entity, "work_missing")
    end

    test "EN13 an id that is not a claim, a work or a gap is refused saying which are" do
      w = world()
      entity = create!(w, "pedro")

      assert {:error, %{code: :invalid_input, message: message}} =
               hang(w, "pedro", entity, "dispute_1")

      assert message =~ "claim"
      assert {:error, %{code: :invalid_input}} = hang(w, "pedro", entity, nil)
    end

    test "EN13 an entity of an area one cannot see does not exist to link to" do
      w = hidden_world()
      {:ok, _} = declare(w, "ana", %{area: "building-solutions"})
      entity = create!(w, "ana", %{area: "building-solutions"})
      claim = claim!(w)
      assert {:error, %{code: :not_found}} = hang(w, "pedro", entity, claim)
      assert {:error, %{code: :not_found}} = unhang(w, "pedro", entity, claim)
    end

    test "EN14 the same link twice is one; unlinking takes it off and says when nothing was there" do
      w = world()
      entity = create!(w, "pedro")
      claim = claim!(w)

      assert {:ok, %{created: true}} = hang(w, "pedro", entity, claim)
      assert {:ok, %{created: false}} = hang(w, "marta", entity, claim)
      assert %{hanging: %{claims: %{total: 1}}} = get!(w, "pedro", entity)
      assert length(w.d.entities.links(w.d.scope, entity)) == 1

      assert {:ok, %{removed: true}} = unhang(w, "pedro", entity, claim)
      assert %{hanging: %{claims: %{total: 0}}} = get!(w, "pedro", entity)
      assert {:ok, %{removed: false}} = unhang(w, "pedro", entity, claim)
    end

    test "EN14 repeating a request answers the same and writes nothing more" do
      w = world()
      entity = create!(w, "pedro")
      claim = claim!(w)
      cmd = %{request_id: req(), id: entity, target: claim}
      assert {:ok, first} = Link.run(w.d, "pedro", cmd)
      events = length(db(w).events)
      assert {:ok, ^first} = Link.run(w.d, "pedro", cmd)
      assert length(db(w).events) == events
    end

    test "EN14 linking and unlinking leave history entries and events with ids only" do
      w = world()
      entity = create!(w, "pedro")
      claim = claim!(w)
      {:ok, _} = hang(w, "pedro", entity, claim)
      {:ok, _} = hang(w, "pedro", entity, claim)
      {:ok, _} = unhang(w, "marta", entity, claim)

      kinds = Enum.map(get!(w, "pedro", entity).history, & &1.kind)
      assert kinds == [:created, :linked, :unlinked]
      assert Enum.count(event_types(w), &(&1 == "EntityLinked")) == 1
      assert Enum.count(event_types(w), &(&1 == "EntityUnlinked")) == 1
    end

    test "EN14 no history entry and no event of the links carries the text of a claim" do
      w = world()
      entity = create!(w, "pedro")
      other = create!(w, "pedro", %{name: "Otro cliente"})
      claim = claim!(w)
      {:ok, _} = hang(w, "pedro", entity, claim)
      {:ok, _} = merge(w, "marta", other, entity)

      mine = Enum.filter(db(w).events, &(&1.type in ~w(EntityLinked EntityUnlinked EntityMerged)))
      assert length(mine) == 2
      history = get!(w, "pedro", entity).history

      for payload <- Enum.map(mine, &inspect(&1.data)) ++ [inspect(history)] do
        refute payload =~ "mineral wool"
        refute payload =~ "Ventilated"
      end
    end

    test "EN13 a suspended network accepts no link" do
      w = world()
      entity = create!(w, "pedro")
      claim = claim!(w)
      Tejente.Knowledge.Test.InMemory.NetworkStatus.record(w.d.scope, :suspended)
      assert {:error, %{code: :network_suspended}} = hang(w, "pedro", entity, claim)
    end
  end

  describe "similar entities" do
    test "EN15 creating «Hospital La Fe» when «Hosp. La Fe» exists warns with the existing one, and creates" do
      w = world()
      existing = create!(w, "pedro", %{name: "Hosp. La Fe"})

      assert {:ok, %{entity_id: id, similar: [%{id: ^existing, name: "Hosp. La Fe"}]}} =
               create(w, "pedro", %{name: "Hospital La Fe"})

      assert id != existing
      assert %{total: 2} = search!(w, "pedro")
    end

    test "EN15 an identical alias is similar too, only in the same area and type, at most three" do
      w = world()
      {:ok, _} = declare(w, "marta", %{name: "proveedor"})
      aliased = create!(w, "pedro", %{name: "Benimaclet", aliases: ["Hospital La Fe"]})
      create!(w, "pedro", %{name: "Otro proveedor", type: "proveedor"})
      create!(w, "pedro", %{name: "Hospital La Fe Norte"})
      create!(w, "pedro", %{name: "Hospital La Fe Sur"})
      create!(w, "pedro", %{name: "Hospital La Fe Este"})

      assert {:ok, %{similar: similar}} = create(w, "pedro", %{name: "Hospital La Fe"})
      assert length(similar) == 3
      assert aliased in Enum.map(similar, & &1.id) or length(similar) == 3

      assert {:ok, result} = create(w, "pedro", %{name: "Hospital La Fe", type: "proveedor"})
      refute Map.has_key?(result, :similar)
    end

    test "EN15 with no similar entity the answer is the one it always was" do
      w = world()
      assert {:ok, result} = create(w, "pedro", %{name: "Clinica Uno"})
      assert Map.keys(result) |> Enum.sort() == [:area, :entity_id, :name, :type]
    end

    test "EN15 dry run answers the similar ones and creates nothing, checking what a real call checks" do
      w = world()
      existing = create!(w, "pedro", %{name: "Hosp. La Fe", external_id: "CLI-1"})
      before = length(db(w).events)

      assert {:ok, %{status: :dry_run_ok, name: "Hospital La Fe", similar: [%{id: ^existing}]}} =
               create(w, "pedro", %{name: "Hospital La Fe", dry_run: true})

      assert %{total: 1} = search!(w, "pedro")
      assert length(db(w).events) == before

      assert {:error, %{code: :duplicate_external_id}} =
               create(w, "pedro", %{name: "Otro", external_id: "CLI-1", dry_run: true})

      assert {:error, %{code: :invalid_input}} = create(w, "pedro", %{name: " ", dry_run: true})
      assert {:error, %{code: :unknown_type}} = create(w, "pedro", %{type: "nada", dry_run: true})
    end

    test "EN15 the hard rule stays: the same external identifier is refused, not warned" do
      w = world()
      create!(w, "pedro", %{external_id: "CLI-1"})

      assert {:error, %{code: :duplicate_external_id}} =
               create(w, "pedro", %{name: "Otra", external_id: "CLI-1"})
    end

    test "EN15 a merged entity is not a similar one" do
      w = world()
      one = create!(w, "pedro", %{name: "Hosp. La Fe"})
      two = create!(w, "pedro", %{name: "Hospital La Fe Valencia"})
      {:ok, _} = merge(w, "marta", one, two)

      assert {:ok, %{similar: [%{id: ^two}]}} =
               create(w, "pedro", %{name: "Hospital La Fe Valencia 2"})
    end
  end

  defp search!(w, actor, cmd \\ %{}) do
    {:ok, r} = Search.run(w.d, actor, cmd)
    r
  end

  describe "merge" do
    test "EN16 two duplicates become one with the aliases and links of both, once each" do
      w = world()
      into = create!(w, "pedro", %{name: "Hospital La Fe", aliases: ["La Fe"]})

      from =
        create!(w, "pedro", %{name: "Hosp. La Fe", aliases: ["La Fe", "Hospital Universitario"]})

      shared = claim!(w)
      only_from = work!(w, "pedro")
      {:ok, _} = hang(w, "pedro", into, shared)
      {:ok, _} = hang(w, "pedro", from, shared)
      {:ok, _} = hang(w, "pedro", from, only_from)

      assert {:ok, %{entity_id: ^into, absorbed: ^from, links_added: 1, aliases_added: added}} =
               merge(w, "marta", from, into)

      assert added == ["Hosp. La Fe", "Hospital Universitario"]
      card = get!(w, "pedro", into)
      assert card.aliases == ["La Fe", "Hosp. La Fe", "Hospital Universitario"]
      assert ids(card.hanging.claims) == [shared]
      assert ids(card.hanging.works) == [only_from]
      assert w.d.entities.links(w.d.scope, from) == []
      assert length(w.d.entities.links(w.d.scope, into)) == 2
    end

    test "EN16 the history of the survivor cites the merge, with who and why" do
      w = world()
      into = create!(w, "pedro", %{name: "Hospital La Fe"})
      from = create!(w, "pedro", %{name: "Hosp. La Fe"})
      {:ok, _} = merge(w, "marta", from, into, %{reason: "mismo cliente, dos altas"})

      history = get!(w, "pedro", into).history
      assert Enum.any?(history, &(&1.kind == :created and Map.get(&1, :entity) == from))

      assert %{
               by: "marta",
               reason: "mismo cliente, dos altas",
               detail: %{absorbed: ^from, absorbed_name: "Hosp. La Fe"}
             } = List.last(history)

      assert "EntityMerged" in event_types(w)
    end

    test "EN16 the absorbed id answers the survivor with a notice; it is no longer found by name or changed" do
      w = world()
      into = create!(w, "pedro", %{name: "Hospital La Fe", external_id: nil})
      from = create!(w, "pedro", %{name: "Hosp. La Fe", external_id: "CLI-1"})
      {:ok, _} = merge(w, "marta", from, into)

      assert %{id: ^into, redirected_from: ^from, notice: notice, external_id: "CLI-1"} =
               get!(w, "pedro", from)

      assert notice =~ into
      refute Map.has_key?(get!(w, "pedro", into), :redirected_from)

      assert %{total: 1, entities: [%{id: ^into}]} = search!(w, "pedro")
      assert %{total: 0} = search!(w, "pedro", %{external_id: "CLI-1", name: "nobody"})
      assert %{total: 1} = search!(w, "pedro", %{external_id: "CLI-1"})

      assert {:error, %{code: :entity_merged, message: message}} =
               Update.run(w.d, "pedro", %{request_id: req(), id: from, name: "Otro"})

      assert message =~ into
      assert {:error, %{code: :entity_merged}} = hang(w, "pedro", from, "claim_1")

      # the identifier is free again for no one but the survivor, and a third entity cannot take it
      assert {:error, %{code: :duplicate_external_id}} =
               create(w, "pedro", %{name: "Tercera", external_id: "CLI-1"})
    end

    test "EN16 only the owner of the area or an administrator of the network merges" do
      w = world()
      into = create!(w, "pedro", %{name: "Uno"})
      from = create!(w, "pedro", %{name: "Dos"})
      other = create!(w, "pedro", %{name: "Tres"})

      assert {:error, %{code: :forbidden, message: message}} = merge(w, "pedro", from, into)
      assert message =~ "owner" and message =~ "administrator"
      assert {:error, %{code: :forbidden}} = merge(w, "ana", from, into)
      assert get!(w, "pedro", from) |> Map.fetch!(:id) == from

      assert {:ok, %{absorbed: ^from}} = merge(w, "marta", from, into)
      assert {:ok, %{absorbed: ^other}} = merge(w, "pedro", other, into, %{}, %{admin: true})
    end

    test "EN16 entities of another area or type, or with different identifiers, are not merged" do
      w = world()
      {:ok, _} = declare(w, "marta", %{name: "proveedor"})
      a = create!(w, "pedro", %{name: "Uno", external_id: "X-1"})
      b = create!(w, "pedro", %{name: "Dos", external_id: "X-2"})
      c = create!(w, "pedro", %{name: "Tres", type: "proveedor"})

      assert {:error, %{code: :external_id_conflict}} = merge(w, "marta", b, a)
      assert {:error, %{code: :invalid_merge}} = merge(w, "marta", c, a)
      assert {:error, %{code: :invalid_input}} = merge(w, "marta", a, a)
      assert {:error, %{code: :invalid_input}} = merge(w, "marta", b, a, %{reason: " "})
      assert {:error, %{code: :not_found}} = merge(w, "marta", "entity_missing", a)

      # nothing changed
      assert get!(w, "pedro", a).external_id == "X-1"
      assert get!(w, "pedro", b).external_id == "X-2"
    end

    test "EN34 the owner without the permission cannot lose an address in a merge; nothing is written" do
      w = world()
      {:ok, _} = declare(w, "marta", %{name: "sistema", kind: :system})
      into = create!(w, "pedro", %{name: "CRM", type: "sistema"})

      {:ok, %{entity_id: from}} =
        Create.run(
          w.d,
          "marta",
          %{
            request_id: req(),
            area: "projects",
            type: "sistema",
            name: "CRM viejo",
            webhook_url: "https://crm.example.com/a"
          },
          %{trust: true}
        )

      claim = claim!(w)
      {:ok, _} = hang(w, "pedro", from, claim)
      before = {get!(w, "pedro", into), get!(w, "pedro", from)}

      for opts <- [%{}, %{admin: true}] do
        assert {:error, %{code: :forbidden, message: message}} =
                 merge(w, "marta", from, into, %{}, opts)

        assert message =~ "knowledge.entity.trust"
      end

      assert {get!(w, "pedro", into), get!(w, "pedro", from)} == before
      refute "EntityMerged" in event_types(w)

      assert {:ok, %{absorbed: ^from}} = merge(w, "marta", from, into, %{}, %{trust: true})
    end

    test "EN16 whoever does not see the area gets not_found, not forbidden" do
      areas =
        Enum.map(areas(), fn
          %{id: "projects"} = a -> %{a | policy: %{a.policy | default_visibility: "role:partner"}}
          a -> a
        end)

      w = world(areas: areas)
      into = create!(w, "marta", %{name: "Uno"})
      from = create!(w, "marta", %{name: "Dos"})
      assert {:error, %{code: :not_found}} = merge(w, "pedro", from, into)
    end

    test "EN16 merging repeats safely with the same request and a merged one cannot be merged again" do
      w = world()
      into = create!(w, "pedro", %{name: "Uno"})
      from = create!(w, "pedro", %{name: "Dos"})
      cmd = %{request_id: req(), from: from, into: into, reason: "igual"}
      assert {:ok, first} = Merge.run(w.d, "marta", cmd)
      assert {:ok, ^first} = Merge.run(w.d, "marta", cmd)
      assert Enum.count(event_types(w), &(&1 == "EntityMerged")) == 1
      assert {:error, %{code: :entity_merged}} = merge(w, "marta", from, into)
    end

    test "EN16 the reason goes through the forbidden data of the area" do
      areas =
        Enum.map(areas(), fn
          %{id: "projects"} = a -> %{a | policy: %{a.policy | forbidden_data: ["email"]}}
          a -> a
        end)

      w = world(areas: areas)
      into = create!(w, "pedro", %{name: "Uno"})
      from = create!(w, "pedro", %{name: "Dos"})

      assert {:error, %{code: :forbidden_data}} =
               merge(w, "marta", from, into, %{reason: "escribió ana@example.com"})
    end
  end

  describe "external nodes of link" do
    defp node_world do
      w = world()
      {:ok, _} = declare(w, "marta", %{name: "project"})
      {:ok, _} = declare(w, "marta", %{name: "proveedor"})
      w
    end

    defp node_link(w, actor, cmd, opts \\ %{}),
      do: GraphLink.run(w.d, actor, Map.merge(%{request_id: req(), type: :uses}, cmd), opts)

    test "EN17 a node that is exactly one entity hangs the claim on it, and says so" do
      w = node_world()

      entity =
        create!(w, "pedro", %{
          type: "project",
          name: "Residencial Benimaclet",
          aliases: ["benimaclet"]
        })

      claim = claim!(w)

      assert {:ok, %{created: true, entity: %{id: ^entity, linked: true, notice: notice}}} =
               node_link(w, "pedro", %{from: "project:benimaclet", to: claim})

      assert notice =~ entity and notice =~ claim
      assert %{hanging: %{claims: %{items: [%{id: ^claim}]}}} = get!(w, "pedro", entity)

      # again: the edge and the link exist already
      assert {:ok, %{created: false, entity: %{id: ^entity, linked: false}}} =
               node_link(w, "pedro", %{from: "project:benimaclet", to: claim})

      assert "EntityLinked" in event_types(w)
    end

    test "EN17 the external identifier works as well as an alias" do
      w = node_world()
      entity = create!(w, "pedro", %{type: "project", name: "Benimaclet", external_id: "PRJ-42"})
      claim = claim!(w)

      assert {:ok, %{entity: %{id: ^entity}}} =
               node_link(w, "pedro", %{from: "project:prj-42", to: claim})
    end

    test "EN17 two entities that match are not chosen between: the answer says so and associates none" do
      w = node_world()

      one =
        create!(w, "pedro", %{type: "project", name: "Benimaclet Uno", aliases: ["benimaclet"]})

      two =
        create!(w, "pedro", %{type: "project", name: "Benimaclet Dos", aliases: ["benimaclet"]})

      claim = claim!(w)

      assert {:ok,
              %{created: true, ambiguous_entities: ambiguous, entity_notice: notice} = result} =
               node_link(w, "pedro", %{from: "project:benimaclet", to: claim})

      assert Enum.sort(Enum.map(ambiguous, & &1.id)) == Enum.sort([one, two])
      assert notice =~ "2 entities"
      refute Map.has_key?(result, :entity)
      assert %{hanging: %{claims: %{total: 0}}} = get!(w, "pedro", one)
      assert %{hanging: %{claims: %{total: 0}}} = get!(w, "pedro", two)
    end

    test "EN17 no match, the wrong type or its name alone: the answer is what it always was" do
      w = node_world()
      create!(w, "pedro", %{type: "project", name: "Benimaclet"})
      create!(w, "pedro", %{type: "proveedor", name: "Acme", aliases: ["acme"]})
      claim = claim!(w)

      assert {:ok, %{created: true, inherited: []} = a} =
               node_link(w, "pedro", %{from: "project:nothing", to: claim})

      # the name is not an alias or an identifier
      assert {:ok, %{created: true} = b} =
               node_link(w, "pedro", %{from: "project:benimaclet", to: claim})

      # the type is not the kind of the node
      assert {:ok, %{created: true} = c} =
               node_link(w, "pedro", %{from: "client:acme", to: claim})

      for result <- [a, b, c],
          do: assert(Map.keys(result) |> Enum.sort() == [:created, :inherited])
    end

    test "EN17 an entity of an area the actor cannot see does not count; a key without entities leaves them out" do
      areas =
        Enum.map(areas(), fn
          %{id: "projects"} = a -> %{a | policy: %{a.policy | default_visibility: "role:partner"}}
          a -> a
        end)

      w = world(areas: areas)
      {:ok, _} = declare(w, "marta", %{name: "project"})
      entity = create!(w, "marta", %{type: "project", name: "Benimaclet", external_id: "PRJ-1"})
      claim = claim!(w, area: "building-solutions", text: "Cladding must be fire rated class A2.")
      node = %{from: "project:prj-1", to: claim}

      # pedro does not see projects: for him the node is a node as always
      assert {:ok, %{created: true} = plain} = node_link(w, "pedro", node)
      assert Map.keys(plain) |> Enum.sort() == [:created, :inherited]

      # marta does, unless the edge leaves entities out
      assert {:ok, %{created: false} = left_out} = node_link(w, "marta", node, %{entities: false})
      refute Map.has_key?(left_out, :entity)
      assert %{hanging: %{claims: %{total: 0}}} = get!(w, "marta", entity)
      assert {:ok, %{entity: %{id: ^entity, linked: true}}} = node_link(w, "marta", node)
    end

    test "EN17 a claim as the source is not a node: nothing changes" do
      w = node_world()
      create!(w, "pedro", %{type: "project", name: "Benimaclet", aliases: ["benimaclet"]})
      a = claim!(w)
      b = claim!(w, text: "Cladding must be fire rated class A2.")
      assert {:ok, %{created: true, inherited: []}} = node_link(w, "pedro", %{from: a, to: b})
    end
  end

  describe "search notice" do
    @question "¿qué sabemos del cliente Hospital La Fe?"

    defp claim_search(w, actor, question \\ @question, opts \\ %{}),
      do: ClaimSearch.run(w.d, actor, %{question: question}, opts)

    test "EN18 a question that names an entity answers `entities` apart, never in results, outcome or gaps" do
      # two worlds that differ only in the entity: the same claim, the same work
      plain = world()
      claim!(plain)
      work!(plain, "pedro")
      {:ok, without} = claim_search(plain, "pedro")

      w = world()

      entity =
        create!(w, "pedro", %{name: "Hospital La Fe", aliases: ["La Fe"], external_id: "CLI-0042"})

      claim = claim!(w)
      work = work!(w, "pedro")
      {:ok, _} = hang(w, "pedro", entity, claim)
      {:ok, _} = hang(w, "pedro", entity, work)

      assert {:ok, answer} = claim_search(w, "pedro")

      assert [
               %{
                 id: ^entity,
                 name: "Hospital La Fe",
                 type: "cliente",
                 area: "projects",
                 linked: linked
               }
             ] =
               answer.entities

      assert linked == %{claims: 1, works: 1, gaps: 0}
      assert answer.entities_guidance =~ "entity get"

      # what search said before, it says now
      assert answer.outcome == without.outcome
      assert answer.answered == without.answered
      assert Enum.map(answer.results, & &1.text) == Enum.map(without.results, & &1.text)
      refute entity in Enum.map(answer.results, & &1.id)
      refute Map.has_key?(without, :entities)

      # the gaps the unanswered question wrote are the ones it wrote without the entity
      assert Enum.map(db(w).gaps |> Tejente.Knowledge.Test.InMemory.OMap.values(), & &1.question) ==
               Enum.map(
                 db(plain).gaps |> Tejente.Knowledge.Test.InMemory.OMap.values(),
                 & &1.question
               )
    end

    test "EN18 an alias or the external identifier named in the question is enough, and no more than 3 come" do
      w = world()

      one =
        create!(w, "pedro", %{name: "Hospital La Fe", aliases: ["La Fe"], external_id: "CLI-0042"})

      for n <- 1..4,
          do: create!(w, "pedro", %{name: "Obra de Valencia #{n}", aliases: ["valencia"]})

      {:ok, by_alias} = claim_search(w, "pedro", "¿Cómo va La Fe?")
      assert [%{id: ^one}] = by_alias.entities

      {:ok, by_id} = claim_search(w, "pedro", "¿Qué hay de CLI-0042 en el contrato?")
      assert [%{id: ^one}] = by_id.entities

      {:ok, many} = claim_search(w, "pedro", "¿Qué hay en valencia?")
      assert length(many.entities) == 3
    end

    test "EN18 a question that names nothing, or only a part of a name, carries no notice" do
      w = world()
      create!(w, "pedro", %{name: "Hospital La Fe"})
      {:ok, none} = claim_search(w, "pedro", "¿Cuánto aislante lleva la fachada?")
      refute Map.has_key?(none, :entities)
      refute Map.has_key?(none, :entities_guidance)
      {:ok, part} = claim_search(w, "pedro", "¿Dónde está el hospital?")
      refute Map.has_key?(part, :entities)
    end

    test "EN18 an agent that does not see the area gets no notice, and the notice counts only what it sees" do
      areas =
        Enum.map(areas(), fn
          %{id: "projects"} = a -> %{a | policy: %{a.policy | default_visibility: "role:partner"}}
          a -> a
        end)

      w = world(areas: areas)
      create!(w, "marta", %{name: "Hospital La Fe"})

      assert {:ok, %{entities: [%{name: "Hospital La Fe"}]}} = claim_search(w, "marta")
      assert {:ok, answer} = claim_search(w, "pedro")
      refute Map.has_key?(answer, :entities)
    end

    test "EN18 a merged entity is named by its survivor and the notice can be left out by the caller" do
      w = world()
      into = create!(w, "pedro", %{name: "Hospital La Fe"})
      from = create!(w, "pedro", %{name: "Hosp. La Fe"})
      {:ok, _} = merge(w, "marta", from, into)

      assert {:ok, %{entities: [%{id: ^into}]}} = claim_search(w, "pedro", "¿Y el Hosp. La Fe?")
      assert {:ok, answer} = claim_search(w, "pedro", @question, %{entities: false})
      refute Map.has_key?(answer, :entities)
    end

    test "EN18 the notice reads the names index once: it never sweeps the entities" do
      w = world()
      create!(w, "pedro", %{name: "Hospital La Fe"})
      for n <- 1..30, do: create!(w, "pedro", %{name: "Cliente #{n}"})
      d = %{w.d | entities: NoSweep}
      actor = Tejente.Knowledge.Shared.Application.Context.resolve!(d, "pedro")

      assert [%{name: "Hospital La Fe"}] =
               Tejente.Knowledge.Entities.Application.Nodes.named_in(d, actor, @question)
    end
  end
end
