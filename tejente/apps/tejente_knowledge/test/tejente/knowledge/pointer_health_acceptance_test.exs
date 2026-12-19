defmodule Tejente.Knowledge.PointerHealthAcceptanceTest do
  @moduledoc """
  PT-HEALTH (SPRINT-026): a network of simulation the test creates, on real Postgres. A pointer is marked broken,
  the answer of a linked claim says not to use it, the owner gets one handoff, three days later there is one gap
  and verifying ok closes it; a year later it is stale. The health survives the round trip through its columns,
  and the object in `data` has none of the new fields, so the previous release still reads it.
  """
  use ExUnit.Case, async: false

  import Tejente.Knowledge.Test.SimulationFixture, except: [setup: 0, setup: 1, link: 4, link: 5]

  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Entities.Application.{Create, DeclareType}
  alias Tejente.Knowledge.Pointers.Application.{Get, Health, Link, Propose, Verify}
  alias Tejente.Knowledge.Search.Application.GetClaim
  alias Tejente.Knowledge.Shared.Infrastructure.Repo
  alias Tejente.Knowledge.Test.InMemory.Clock
  alias Tejente.Knowledge.Test.Postgres
  alias Tejente.Knowledge.Test.SimulationFixture, as: Sim

  @moduletag :postgres

  @direction "socia_directora"
  @architect "arquitecta_proyectos"

  setup_all do: Postgres.real_connections()

  setup do
    w = Sim.setup()
    %{w: %{w | d: struct!(w.d, Postgres.empty_stores())}}
  end

  defp health!(w) do
    {:ok, r} = Health.run(w.d)
    r
  end

  defp verify!(w, id, fields),
    do:
      {:ok, _} =
        Verify.run(w.d, @architect, Map.merge(%{request_id: req(), id: id}, Map.new(fields)))

  defp count(table),
    do: Repo.query!("SELECT count(*) FROM knowledge.#{table}").rows |> hd() |> hd()

  test "PT-HEALTH broken, told once, a gap after three days, closed by ok; stale after a year", %{
    w: w
  } do
    {:ok, _} =
      DeclareType.run(w.d, @direction, %{
        request_id: req(),
        area: "proyectos",
        name: "sistema",
        kind: :system
      })

    {:ok, %{entity_id: erp}} =
      Create.run(w.d, @architect, %{
        request_id: req(),
        area: "proyectos",
        type: "sistema",
        name: "ERP"
      })

    {:ok, %{pointer_id: id}} =
      Propose.run(w.d, @architect, %{
        request_id: req(),
        area: "proyectos",
        name: "Clientes del ERP",
        description: "Facturación",
        destination: erp,
        mcp: %{name: "erp-mcp"},
        tool: "get_client"
      })

    {:ok, _} = Decide.run(w.d, @direction, %{request_id: req(), ids: [id], action: :approve})
    claim = active_claim(w, area: "proyectos", text: "La fachada ventilada usa 8 cm de lana.")

    {:ok, _} =
      Link.run(w.d, @direction, %{request_id: req(), id: id, target: claim, use_note: "Precio."})

    verify!(w, id, outcome: :broken, reason: "El servidor no responde")
    assert count("handoffs") == 1

    {:ok, %{pointers: [seen]}} = GetClaim.run(w.d, @architect, %{id: claim})
    assert %{status: :broken, broken_reason: "El servidor no responde"} = seen
    assert seen.instruction =~ "Do not use this pointer"

    Clock.advance_days(w.env, 3)
    assert %{notified: [], gaps: [gap]} = health!(w)
    assert %{notified: [], gaps: []} = health!(w)
    assert {count("handoffs"), count("gaps")} == {1, 1}

    stored = w.d.pointers.get(w.d.scope, id)
    assert stored.health == :broken
    assert stored.verified_by == @architect
    assert %{kind: :broken, gap_id: ^gap, notified_at: %DateTime{}} = stored.episode

    [[fields]] =
      Repo.query!("SELECT data->'f' FROM knowledge.pointers WHERE id = $1", [id]).rows

    for hidden <- ~w(verified_by broken_reason broken_at episode),
        do: refute(Map.has_key?(fields, hidden))

    verify!(w, id, outcome: :ok)
    assert w.d.gaps.get(w.d.scope, gap).state == :closed

    Clock.advance_days(w.env, 366)
    assert %{stale: [^id], notified: [^id]} = health!(w)
    assert %{stale: [], notified: []} = health!(w)
    assert count("handoffs") == 2
    assert {:ok, %{status: :stale, health: :stale}} = Get.run(w.d, @architect, %{id: id})
  end
end
