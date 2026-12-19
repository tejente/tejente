defmodule Tejente.Knowledge.EntitiesAcceptanceTest do
  @moduledoc """
  EN-ACCEPT (SPRINT-023): acceptance of the work «light entities» in a network of simulation that the test
  creates, on real Postgres (no sandbox: locks and transactions as in production). The studio has an area of
  clients that only direction and projects see, and an area of projects. In order: the owners declare «cliente»
  and «proyecto»; entities are created with aliases and an external identifier; claims, a work and a gap are
  hung on them; the catalog says who sees what; the search finds by alias and by identifier; an almost
  duplicate warns and merging keeps the links; the search of claims warns that the client exists; and deleting
  the client removes its card and the claims that hang only on it, unlinks the rest and leaves no text of it in
  any table, only a tombstone with no data. The agents and the people are plain actors of the world: no MCP,
  no HTTP; those edges have their own tests.
  """
  use ExUnit.Case, async: false

  import Tejente.Knowledge.Test.SimulationFixture, except: [setup: 0, setup: 1]

  alias Tejente.Knowledge.Entities.Application.{
    Catalog,
    Create,
    DeclareType,
    Delete,
    Get,
    Link,
    Merge,
    Search,
    Update
  }

  alias Tejente.Knowledge.Gaps.Application.ReportGap
  alias Tejente.Knowledge.Search.Application.Search, as: ClaimSearch
  alias Tejente.Knowledge.Shared.Domain.Area
  alias Tejente.Knowledge.Shared.Infrastructure.{Repo, TenantGuard}
  alias Tejente.Knowledge.Test.Postgres
  alias Tejente.Knowledge.Test.SimulationFixture, as: Sim
  alias Tejente.Knowledge.Work.Application.Create, as: CreateWork

  @moduletag :postgres

  @direction "socia_directora"
  @projects "socio_tecnico"
  @architect "arquitecta_proyectos"
  @agent "estructurista"
  @site "arquitecto_obra"

  @payment "Benimaclet pays its invoices at 30 days and prefers deliveries on Tuesdays."
  @shared "The glossary term zorbulon is shared by two clients."
  @needles ["Residencial Benimaclet", "Benimaclet SL", "CLI-0042", @payment]

  setup_all do: Postgres.real_connections()

  setup do
    clients = %Area{
      id: "clientes",
      owner: "role:direccion",
      policy: policy(level: :open, default_visibility: "role:proyectos")
    }

    w = Sim.setup(areas: Sim.areas() ++ [clients])
    w = %{w | d: struct!(w.d, Postgres.empty_stores())}

    declare!(w, @direction, "clientes", "cliente")
    declare!(w, @projects, "proyectos", "proyecto")
    %{w: w}
  end

  defp declare!(w, owner, area, name) do
    {:ok, _} =
      DeclareType.run(w.d, owner, %{
        request_id: req(),
        area: area,
        name: name,
        kind: :generic,
        description: "d"
      })
  end

  defp create(w, actor, fields),
    do:
      Create.run(
        w.d,
        actor,
        Map.merge(%{request_id: req(), area: "clientes", type: "cliente"}, Map.new(fields))
      )

  defp create!(w, actor, fields) do
    {:ok, %{entity_id: id}} = create(w, actor, fields)
    id
  end

  defp hang!(w, entity, target),
    do: {:ok, _} = Link.run(w.d, @architect, %{request_id: req(), id: entity, target: target})

  defp rows_of(table),
    do: Repo.query!("SELECT t::text FROM knowledge.#{table} t").rows |> Enum.map(&hd/1)

  defp tables_mentioning(needles) do
    for table <- TenantGuard.tables(),
        Enum.any?(rows_of(table), fn row -> Enum.any?(needles, &String.contains?(row, &1)) end),
        do: table
  end

  test "EN-ACCEPT the owners declare, the architect creates, links and finds; the catalog is by who asks; a duplicate is merged; the client is deleted for good",
       %{w: w} do
    # 1. one area declares «cliente» and another «proyecto»; both are in the catalog of whoever sees them
    assert {:ok, catalog} = Catalog.run(w.d, @architect)

    assert [
             %{area: "clientes", types: [%{name: "cliente"}]},
             %{area: "proyectos", types: [%{name: "proyecto"}]}
           ] =
             Enum.sort_by(catalog, & &1.area)

    # 2. entities with aliases and an external identifier
    client =
      create!(w, @architect,
        name: "Residencial Benimaclet",
        aliases: ["Benimaclet SL", "Res. Benimaclet"],
        external_id: "CLI-0042"
      )

    project =
      create!(w, @projects,
        area: "proyectos",
        type: "proyecto",
        name: "Torre Norte",
        external_id: "PRJ-7"
      )

    other_client = create!(w, @architect, name: "Mislata Promociones")

    # 3. claims, a work and a gap hang on them
    exclusive = active_claim(w, area: "clientes", author: @architect, text: @payment)
    shared = active_claim(w, area: "clientes", author: @architect, text: @shared)
    for target <- [exclusive, shared], do: hang!(w, client, target)
    hang!(w, other_client, shared)

    {:ok, %{work_id: work}} =
      CreateWork.run(w.d, @architect, %{
        request_id: req(),
        area: "clientes",
        title: "Review the Benimaclet contract",
        links: [%{type: :claim, id: exclusive}]
      })

    {:ok, %{gap_id: gap}} =
      ReportGap.run(w.d, @architect, %{
        request_id: req(),
        question: "Who signs for Benimaclet?",
        suggested_area: "clientes"
      })

    hang!(w, client, work)
    hang!(w, client, gap)
    hang!(w, project, shared)

    # 4. the catalog depends on who asks: the agent without access to clients sees neither the type nor the entities
    assert {:ok, []} = Catalog.run(w.d, @agent)
    # whoever sees the projects and not the clients sees «proyecto» only
    assert {:ok, [%{area: "proyectos"}]} = Catalog.run(w.d, @site)
    assert {:error, %{code: :area_not_found}} = Catalog.run(w.d, @agent, %{area: "clientes"})
    assert {:ok, %{entities: []}} = Search.run(w.d, @agent, %{text: "Benimaclet"})
    assert {:error, %{code: :not_found}} = Get.run(w.d, @agent, %{id: client})

    assert {:ok, seen} = Catalog.run(w.d, @architect)

    assert %{types: [%{name: "cliente", entities: 2}]} =
             Enum.find(seen, &(&1.area == "clientes"))

    # 5. the search finds by alias and by external identifier; the card is whole
    assert {:ok, %{entities: [%{id: ^client}]}} =
             Search.run(w.d, @architect, %{alias: "benimaclet sl"})

    assert {:ok, %{entities: [%{id: ^client}]}} =
             Search.run(w.d, @architect, %{external_id: "CLI-0042"})

    assert {:ok, card} = Get.run(w.d, @architect, %{id: client})
    assert card.name == "Residencial Benimaclet"
    assert card.aliases == ["Benimaclet SL", "Res. Benimaclet"]
    assert card.external_id == "CLI-0042"
    assert card.hanging.claims.total == 2
    assert card.hanging.works.total == 1
    assert card.hanging.gaps.total == 1
    assert Enum.any?(card.history, &(&1.kind == :created))

    # 6. an almost duplicate warns of the similar one, and merging keeps the links
    assert {:ok, %{entity_id: duplicate, similar: [%{id: ^client}]}} =
             create(w, @architect, name: "Benimaclet Residencial", aliases: ["Benimaclet SL"])

    hang!(w, duplicate, gap)

    assert {:error, %{code: :forbidden}} =
             Merge.run(w.d, @architect, %{
               request_id: req(),
               from: duplicate,
               into: client,
               reason: "same client"
             })

    assert {:ok, %{links_added: _}} =
             Merge.run(
               w.d,
               @direction,
               %{request_id: req(), from: duplicate, into: client, reason: "same client"}
             )

    assert {:ok, merged} = Get.run(w.d, @architect, %{id: duplicate})
    assert merged.id == client and merged.redirected_from == duplicate
    assert merged.hanging.claims.total == 2

    # 7. a search of claims about the client warns that the entity exists
    assert {:ok, %{entities: [%{id: ^client}]}} =
             ClaimSearch.run(w.d, @architect, %{
               question: "What do we know about Residencial Benimaclet?"
             })

    # 8. only the administrator trusts a system: the edge says so (`trust`), and an editor without it is refused
    {:ok, _} =
      DeclareType.run(w.d, @direction, %{
        request_id: req(),
        area: "clientes",
        name: "crm",
        kind: :system
      })

    system = create!(w, @architect, type: "crm", name: "CRM")

    assert {:error, %{code: :forbidden}} =
             Update.run(w.d, @architect, %{request_id: req(), id: system, trusted: true})

    assert {:ok, _} =
             Update.run(w.d, @direction, %{request_id: req(), id: system, trusted: true}, %{
               trust: true
             })

    # 9. deleting: not for the architect, who writes but owns nothing here; for the owner, with a reason
    assert {:error, %{code: :forbidden}} =
             Delete.run(w.d, @architect, %{request_id: req(), id: client, reason: "request"})

    before = tables_mentioning(@needles)
    assert "claims" in before and "lexical_index" in before and "entities" in before

    assert {:ok, result} =
             Delete.run(w.d, @direction, %{
               request_id: req(),
               id: client,
               reason: "Request 12 of the data subject"
             })

    assert result.deleted.claims == [exclusive]

    # the gap the search predicted by itself, with the name in its question, goes; the one a person reported stays
    assert [predicted] = result.deleted.gaps
    assert w.d.gaps.get(w.d.scope, predicted) == nil
    assert result.deleted.redirections == [duplicate]
    assert result.unlinked.claims == [shared]
    assert result.unlinked.works == [work]
    assert result.unlinked.gaps == [gap]

    # the shared claim, the work, the gap and the other entities stay; the other entity still has its link
    assert w.d.claims.get(w.d.scope, shared).state == :active
    assert w.d.claims.get(w.d.scope, exclusive) == nil
    assert w.d.work.get(w.d.scope, work).links == []
    assert w.d.gaps.get(w.d.scope, gap)
    assert [%{target_id: ^shared}] = w.d.entities.links(w.d.scope, other_client)
    assert {:ok, %{hanging: %{claims: %{total: 1}}}} = Get.run(w.d, @architect, %{id: project})

    # nothing of the text of what was deleted is left in any table, and the tombstone has no data
    assert tables_mentioning(@needles) == []

    assert {:error, %{code: :gone, details: %{tombstone: tombstone}}} =
             Get.run(w.d, @architect, %{id: client})

    assert tombstone.type == "cliente" and tombstone.area == "clientes"
    assert tombstone.by == @direction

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

    # and it is no longer in the catalog nor in the search
    assert {:ok, seen} = Catalog.run(w.d, @architect)

    assert %{types: [%{name: "cliente", entities: 1}, %{name: "crm", entities: 1}]} =
             Enum.find(seen, &(&1.area == "clientes"))

    assert {:ok, %{entities: []}} = Search.run(w.d, @architect, %{text: "Benimaclet"})
  end
end
