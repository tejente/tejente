defmodule Tejente.Knowledge.PointerMigrationTest do
  @moduledoc """
  PT28 (SPRINT-025, ADR-062): the two old pointer claims of the product area, copied into a network of simulation
  that the test creates, migrated on real Postgres: dry run, run, approve, run again, approve; repeating a run
  makes nothing twice.
  """
  use ExUnit.Case, async: false

  import Tejente.Knowledge.Test.SimulationFixture, except: [setup: 0, setup: 1, link: 4, link: 5]

  alias Tejente.Knowledge.Claims.Application.{Decide, MigrateLegacyPointers}
  alias Tejente.Knowledge.Pointers.Application.{Get, Link, Retire}
  alias Tejente.Knowledge.Search.Application.Search
  alias Tejente.Knowledge.Shared.Domain.Area
  alias Tejente.Knowledge.Shared.Infrastructure.{Repo, TenantGuard}
  alias Tejente.Knowledge.Test.{LegacyPointer, Postgres}
  alias Tejente.Knowledge.Test.SimulationFixture, as: Sim

  @moduletag :postgres

  @direction "socia_directora"
  @roles "Los roles que existen en la red y qué puede hacer cada uno se leen en el propio sistema."
  @subscriptions "Las suscripciones activas de cada persona se leen en el propio sistema."

  setup_all do: Postgres.real_connections()

  setup do
    product = %Area{id: "producto", owner: "role:direccion", policy: policy(level: :open)}
    w = Sim.setup(areas: Sim.areas() ++ [product])
    w = %{w | d: struct!(w.d, Postgres.empty_stores())}

    %{
      w: w,
      roles: old!(w, @roles, %{system: "Tejente MCP", locator: "manage_areas action list"}),
      subscriptions:
        old!(w, @subscriptions, %{system: "Tejente MCP", locator: "list_subscriptions"})
    }
  end

  defp old!(w, text, pointer, fields \\ %{}) do
    {:ok, %{claim_id: id}} =
      LegacyPointer.propose(
        w.d,
        @direction,
        Map.merge(
          %{
            request_id: req(),
            type: :pointer,
            area: "producto",
            text: text,
            pointer: pointer,
            source: %{location: "drive://producto.md", excerpt: text}
          },
          fields
        )
      )

    :ok = w.d.questions.save(w.d.scope, id, 1, ["¿Qué roles existen en la red?"])
    id
  end

  defp migrate!(w, cmd \\ %{}) do
    {:ok, report} = MigrateLegacyPointers.run(w.d, cmd)
    Map.new(report.claims, &{&1.claim_id, &1})
  end

  defp approve!(w, ids) do
    for id <- ids do
      {:ok, %{results: [%{ok: true}]}} =
        Decide.run(w.d, @direction, %{request_id: req(), ids: [id], action: :approve})
    end
  end

  defp snapshot do
    for table <- TenantGuard.tables(), into: %{} do
      {table, Repo.query!("SELECT t::text FROM knowledge.#{table} t ORDER BY 1").rows}
    end
  end

  defp count(table),
    do: Repo.query!("SELECT count(*) FROM knowledge.#{table}").rows |> hd() |> hd()

  test "PT28 an actor who is not the owner fails the linking step before proposing anything (PT17)",
       %{w: w, roles: roles, subscriptions: subscriptions} do
    first = migrate!(w)
    approve!(w, [first[roles].pointer_id, first[subscriptions].pointer_id])
    claims = count("claims")

    report = migrate!(w, %{actor: "arquitecta_proyectos"})
    assert report[roles].status == :failed
    assert report[roles].detail =~ "Only the owner"
    assert count("claims") == claims
    assert count("pointer_links") == 0

    assert migrate!(w)[roles].status == :migrated
  end

  test "PT28 dry run, run twice, approve, run again: once each, and search answers with the pointer",
       %{w: w, roles: roles, subscriptions: subscriptions} do
    # the dry run says what it would do and writes nothing
    before = snapshot()
    dry = migrate!(w, %{dry_run: true})
    assert snapshot() == before

    assert Enum.sort(Enum.flat_map(Map.values(dry), & &1.actions)) ==
             [:create_entity, :declare_type, :propose_pointer, :propose_pointer]

    # step 1: one type, one entity, two pointers, all waiting for the owner
    first = migrate!(w)
    assert first[roles].status == :proposed_pointer
    assert first[subscriptions].status == :proposed_pointer

    second = migrate!(w)
    assert second[roles].status == :waiting_pointer
    assert second[roles].actions == []
    assert {count("entity_types"), count("entities"), count("pointers")} == {1, 1, 2}

    pointer_roles = first[roles].pointer_id
    pointer = w.d.pointers.get(w.d.scope, pointer_roles)
    assert pointer.state == :proposed
    [revision] = w.d.pointers.revisions(w.d.scope, pointer_roles)
    assert revision.tool == "manage_areas"
    assert revision.params == %{"action" => "list"}
    assert revision.mcp == %{name: "Tejente MCP"}
    entity = w.d.entities.get(w.d.scope, pointer.destination)
    assert {entity.name, entity.kind} == {"Tejente MCP", :system}

    approve!(w, [pointer_roles, first[subscriptions].pointer_id])

    # step 3: the fact waits, linked, and the old claim is archived as «migrada»
    plan = migrate!(w, %{dry_run: true})
    assert plan[roles].actions == [:propose_fact, :link, :archive]

    third = migrate!(w)
    assert third[roles].status == :migrated
    assert w.d.claims.get(w.d.scope, roles).state == :archived
    fact = w.d.claims.get(w.d.scope, third[roles].fact_id)
    assert {fact.type, fact.state, fact.text} == {:fact, :proposed, @roles}

    assert [[reason]] =
             Repo.query!(
               "SELECT data::text FROM knowledge.events WHERE stream = $1 AND data::text LIKE '%ClaimArchived%'",
               ["claim:#{roles}"]
             ).rows

    assert reason =~ "migrada"

    # repeating it makes nothing twice
    claims = count("claims")
    assert migrate!(w) == %{}
    assert {count("claims"), count("pointers"), count("pointer_links")} == {claims, 2, 2}

    approve!(w, [fact.id, third[subscriptions].fact_id])

    {:ok, result} = Search.run(w.d, @direction, %{question: "¿Qué roles existen en la red?"})
    hit = Enum.find(result.results, &(&1.id == fact.id))
    assert [%{id: ^pointer_roles, instruction: instruction}] = hit.pointers
    assert instruction =~ "tool `manage_areas` of the MCP Tejente MCP"
    assert instruction =~ "with action=list"
    refute Enum.any?(result.results, &(&1.type == :pointer))
    refute Enum.any?(result.results, &(&1.id == roles))
  end

  test "PT28 a restricted claim is left for a person and nothing of it is copied anywhere",
       %{w: w, roles: roles, subscriptions: subscriptions} do
    secret = "El techo de la oferta secreta se lee en el propio sistema."

    restricted =
      old!(w, secret, %{system: "Sistema reservado", locator: "secret_tool action list"}, %{
        visibility: "role:direccion"
      })

    for cmd <- [%{dry_run: true}, %{}, %{}] do
      report = migrate!(w, cmd)
      assert %{status: :failed, actions: [], detail: detail} = report[restricted]
      assert detail =~ "role:direccion"
      refute Map.has_key?(report[restricted], :pointer_id)
    end

    assert w.d.claims.get(w.d.scope, restricted).state == :active
    assert count("pointers") == 2

    pointers = inspect(w.d.pointers.list(w.d.scope, %{}), limit: :infinity)

    revisions =
      inspect(w.d.pointers.list_revisions(w.d.scope, %{}), limit: :infinity)

    for hidden <- [secret, "Sistema reservado", "secret_tool", @roles, @subscriptions] do
      refute pointers =~ hidden
      refute revisions =~ hidden
    end

    assert migrate!(w)[roles].status == :waiting_pointer
    assert migrate!(w)[subscriptions].status == :waiting_pointer
  end

  test "PT28 the fact keeps the visibility of the old claim; claims that are not active are listed",
       %{w: w} do
    public =
      old!(w, "El horario público se lee en el sistema.", %{system: "s", locator: "t"}, %{
        visibility: "public"
      })

    waiting =
      old!(w, "Otro dato del sistema.", %{system: "s", locator: "u"})

    claim = w.d.claims.get(w.d.scope, waiting)

    w.d.uow.in_area(w.d.scope, claim.area, fn tx ->
      :ok = w.d.claims.save(tx, %{claim | state: :suspect})
    end)

    first = migrate!(w)
    assert %{status: :skipped, actions: [], detail: detail} = first[waiting]
    assert detail =~ "suspect"

    approve!(w, [first[public].pointer_id])
    fact = w.d.claims.get(w.d.scope, migrate!(w)[public].fact_id)
    assert fact.visibility == "public"
  end

  test "PT28 a rejected pointer is not made again", %{w: w, roles: roles} do
    first = migrate!(w)

    {:ok, _} =
      Decide.run(w.d, @direction, %{
        request_id: req(),
        ids: [first[roles].pointer_id],
        action: :reject,
        reason: "no"
      })

    assert migrate!(w)[roles].status == :pointer_rejected
    assert count("pointers") == 2
    assert w.d.claims.get(w.d.scope, roles).state == :active
  end

  test "PT17 a link is stored once per origin, and retiring takes it away", %{w: w, roles: roles} do
    first = migrate!(w)
    id = first[roles].pointer_id
    approve!(w, [id])

    for note <- ["one", "two"] do
      {:ok, _} =
        Link.run(w.d, @direction, %{request_id: req(), id: id, target: roles, use_note: note})
    end

    assert [%{from_type: :claim, from_id: ^roles, use_note: "two"}] =
             w.d.pointers.links_of(w.d.scope, id)

    # retiring removes the stored links and the history, read back from Postgres, keeps them
    {:ok, %{unlinked: 1}} =
      Retire.run(w.d, @direction, %{request_id: req(), id: id, reason: "replaced"})

    assert count("pointer_links") == 0
    {:ok, seen} = Get.run(w.d, @direction, %{id: id})

    assert %{kind: :retired, detail: %{unlinked: [%{type: :claim, id: ^roles}]}} =
             List.last(seen.history)
  end
end
