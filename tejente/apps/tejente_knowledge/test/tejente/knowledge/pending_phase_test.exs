defmodule Tejente.Knowledge.PendingPhaseTest do
  @moduledoc "PN27 (ADR-088): `pending` by the phase of a case."
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture, only: [req: 0]

  alias Tejente.Knowledge.Cases.Application.Start
  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Handoffs.Application.Send
  alias Tejente.Knowledge.Pending.Application.{ApplyChanges, Pending, Sources, Trays}
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory.TrayStore
  alias Tejente.Knowledge.Work.Application, as: Works
  alias Tejente.Knowledge.Workflows.Application.Propose, as: ProposeWorkflow

  @extra [%{id: "lead", kind: :person, roles: ["role:lead", "role:employee"]}]
  @all Enum.map(Sources.all(), & &1.permission())

  defp phase(name, responsible, next \\ nil) do
    %{name: name, responsible: responsible, closes: "c", work_title: "#{name} {case}"}
    |> Map.merge(if next, do: %{next: next}, else: %{})
  end

  # pedro plans and implements (no handoff to himself), who holds role:lead reviews
  defp world do
    w = Fixture.setup(actors: Fixture.actors() ++ @extra)

    {:ok, created} =
      ProposeWorkflow.run(w.d, "pedro", %{
        request_id: req(),
        area: "projects",
        name: "Flow",
        phases: [
          phase("Planificación", %{person: "pedro"}, "Implementación"),
          phase("Implementación", %{person: "pedro"}, "Revisión"),
          phase("Revisión", %{role: "role:lead"})
        ]
      })

    {:ok, %{results: [%{ok: true}]}} =
      Decide.run(w.d, "marta", %{request_id: req(), ids: [created.version_id], action: :approve})

    w
  end

  defp key(id), do: %{key: id, key_id: id, available: [id]}
  defp opts(who), do: Map.put(key(who), :permissions, @all)

  defp start!(w, name) do
    {:ok, started} = Start.run(w.d, "marta", %{request_id: req(), area: "projects", name: name})
    started.work_id
  end

  # closes the work of a phase and returns the one of the next
  defp close!(w, who, id) do
    {:ok, result} =
      Works.Close.run(
        w.d,
        who,
        %{request_id: req(), id: id, outcome: :done, reason: "Ready."},
        key(who)
      )

    result
  end

  # pedro: one work to implement, one to plan, one created by hand and a decision
  defp scenario do
    w = world()
    planned = start!(w, "Acme")
    closed = close!(w, "pedro", planned)
    planning = start!(w, "Globex")

    {:ok, %{work_id: by_hand}} =
      Works.Create.run(
        w.d,
        "marta",
        %{request_id: req(), area: "projects", title: "Implementación", assignees: ["pedro"]},
        key("marta")
      )

    {:ok, _} =
      Send.run(
        w.d,
        "marta",
        %{request_id: req(), to: "pedro", area: "projects", text: "Look."},
        key("marta")
      )

    implementing =
      Enum.find(w.d.work.list(w.d.scope, %{}), &(&1.phase == "Implementación")).id

    {w, %{implementing: implementing, planning: planning, by_hand: by_hand, closed: closed}}
  end

  defp pending(w, who, cmd) do
    {:ok, result} = Pending.run(w.d, who, cmd, opts(who))
    result
  end

  defp items(w, who, cmd),
    do: w |> pending(who, cmd) |> Map.fetch!(:groups) |> Enum.flat_map(& &1.items)

  test "PN27 lists only the work items of a person phase closed into by the same actor" do
    {w, ids} = scenario()
    assert [%{status: :self}] = ids.closed.handoffs

    assert [%{type: :work, id: id}] = items(w, "pedro", %{phase: "implementacion"})
    assert id == ids.implementing

    assert [%{type: :work, id: id, closes_with: %{tool: "handoff"}}] =
             items(w, "pedro", %{phase: "PLANIFICACIÓN"})

    assert id == ids.planning

    # without it, the handoff, the work created by hand and the phase works are all there
    listed = items(w, "pedro", %{})
    assert Enum.any?(listed, &(&1.type == :handoff))
    assert ids.by_hand in Enum.map(listed, & &1.id)
  end

  test "PN27 lists the work of a role phase for who holds the role" do
    {w, ids} = scenario()
    assert items(w, "lead", %{phase: "revision"}) == []
    close!(w, "pedro", ids.implementing)

    assert [%{type: :work, area: "projects"}] = items(w, "lead", %{phase: "revision"})
    assert items(w, "lead", %{phase: "planificacion"}) == []
  end

  test "PN27 totals and summary count the same items, and it combines with area and types" do
    {w, _} = scenario()

    assert %{totals: totals, groups: [_]} = pending(w, "pedro", %{phase: "implementacion"})
    assert totals.total == 1
    assert totals.by_type.work == 1
    assert totals.by_type.handoff == 0
    assert totals.by_urgency == %{blocks: 0, expires: 0, normal: 1}

    assert %{totals: ^totals, types: [%{type: :work, total: 1}]} =
             pending(w, "pedro", %{phase: "implementacion", summary: true})

    assert %{totals: %{total: 1}} =
             pending(w, "pedro", %{phase: "implementacion", area: "projects"})

    assert %{totals: %{total: 0}, groups: []} =
             pending(w, "pedro", %{phase: "implementacion", area: "regulations"})

    assert %{totals: %{total: 0}} =
             pending(w, "pedro", %{phase: "implementacion", types: [:handoff]})

    assert %{totals: %{total: 0}, groups: []} = pending(w, "pedro", %{phase: "Deploy"})
  end

  test "PN27 the stored tray answers as the direct read" do
    {w, ids} = scenario()
    stored = %{w | d: %{w.d | trays: TrayStore}}
    {:ok, _} = Pending.run(stored.d, "pedro", %{}, opts("pedro"))
    {:ok, _} = ApplyChanges.run(stored.d)

    q = Trays.query(stored.d, "pedro", opts("pedro"))
    assert Trays.current?(stored.d, q, TrayStore.get(w.d.scope, "pedro"))

    for cmd <- [
          %{phase: "implementacion"},
          %{phase: "planificacion"},
          %{phase: "implementacion", summary: true},
          %{phase: "Deploy"},
          %{phase: "Deploy", summary: true}
        ] do
      assert pending(stored, "pedro", cmd) == pending(w, "pedro", cmd), inspect(cmd)
    end

    assert [%{id: id}] = items(stored, "pedro", %{phase: "implementacion"})
    assert id == ids.implementing
  end
end
