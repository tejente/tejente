defmodule Tejente.Knowledge.WorkDependsCasesTest do
  @moduledoc """
  WK39 (SPRINT-144): the work of a phase of a case waits and is waited for like any other, and every way a case
  closes a work frees or stops who waited for it.
  """
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture, only: [req: 0]

  alias Tejente.Knowledge.Cases.Application.{Cancel, Get, Start}
  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Work.Application, as: Works
  alias Tejente.Knowledge.Workflows.Application.Propose

  defp world(phases) do
    w = Fixture.setup()

    {:ok, created} =
      Propose.run(w.d, "pedro", %{
        request_id: req(),
        area: "projects",
        name: "Proposals",
        phases: phases
      })

    {:ok, %{results: [%{ok: true}]}} =
      Decide.run(w.d, "marta", %{request_id: req(), ids: [created.version_id], action: :approve})

    {:ok, started} =
      Start.run(w.d, "marta", %{request_id: req(), area: "projects", name: "Acme"})

    Map.merge(w, %{case_id: started.case_id, work_id: started.work_id})
  end

  defp phase(name, fields),
    do:
      Map.merge(
        %{name: name, responsible: %{person: "pedro"}, closes: "c", work_title: "#{name} {case}"},
        Map.new(fields)
      )

  defp key(id), do: %{key: id, key_id: id, available: [id]}

  defp work!(w, title, fields \\ %{}) do
    cmd = Map.merge(%{request_id: req(), area: "projects", title: title}, fields)
    {:ok, %{work_id: id}} = Works.Create.run(w.d, "luis", cmd, key("luis"))
    id
  end

  defp get!(w, id, actor \\ "marta") do
    {:ok, work} = Works.Get.run(w.d, actor, %{id: id})
    work
  end

  defp update(w, who, id, fields),
    do: Works.Update.run(w.d, who, Map.merge(%{request_id: req(), id: id}, fields), key(who))

  defp close(w, who, id, extra \\ %{}) do
    cmd = Map.merge(%{request_id: req(), id: id, outcome: :done, reason: "Ready."}, extra)
    Works.Close.run(w.d, who, cmd, key(who))
  end

  defp said(w, about, opening) do
    for h <- w.d.handoffs.list(w.d.scope),
        h.anchor == %{type: :work, id: about},
        String.starts_with?(hd(h.messages).text, opening),
        do: h.to
  end

  defp case!(w) do
    {:ok, found} = Get.run(w.d, "marta", %{id: w.case_id})
    found
  end

  test "WK39 the work of a phase waits, and the case does not move because of it" do
    w = world([phase("Build", next: "Publish"), phase("Publish", [])])
    legal = work!(w, "Textos")
    before = case!(w)
    assert {:ok, _} = update(w, "pedro", w.work_id, %{add_depends_on: [legal]})

    assert %{waiting: true, state: :open} = get!(w, w.work_id)
    assert case!(w).phase == before.phase

    assert {:error, %{code: :work_waiting}} =
             update(w, "pedro", w.work_id, %{state: :in_progress})

    {:ok, _} = close(w, "luis", legal)
    assert said(w, w.work_id, "Ya puedes empezar") == ["pedro"]
    assert case!(w).phase == "Build"
  end

  test "WK39 a work that waits for a phase is free when the phase is closed done" do
    w = world([phase("Build", next: "Publish"), phase("Publish", [])])
    after_it = work!(w, "Anunciar", %{depends_on: [w.work_id], assignees: ["ana"]})

    assert {:ok, %{case: %{next_work_id: next}}} = close(w, "pedro", w.work_id)
    assert %{waiting: false} = get!(w, after_it)
    assert said(w, after_it, "Ya puedes empezar") == ["ana"]
    # the next visit is another work: nothing waits for it
    assert %{dependents: []} = get!(w, next)
  end

  test "WK39 only the blocked exit sends a case back, and it leaves who waited stuck" do
    w =
      world([
        phase("Draft", next: "Ask"),
        phase("Ask", blocked_exit: "Draft", next: "Send"),
        phase("Send", [])
      ])

    {:ok, %{case: %{next_work_id: ask}}} = close(w, "pedro", w.work_id)
    after_it = work!(w, "Anunciar", %{depends_on: [ask], assignees: ["ana"]})
    {:ok, _} = update(w, "pedro", ask, %{state: :in_progress})
    {:ok, _} = update(w, "pedro", ask, %{state: :blocked, reason: "No data."})

    assert case!(w).phase == "Draft"
    assert %{state: :obsolete} = get!(w, ask)
    assert "ana" in said(w, after_it, "No se puede")
    assert said(w, after_it, "Ya puedes empezar") == []

    # no branch nor next goes back
    assert {:error, %{code: code}} =
             Propose.run(w.d, "pedro", %{
               request_id: req(),
               area: "regulations",
               name: "Backwards",
               phases: [phase("One", next: "Two"), phase("Two", next: "One")]
             })

    assert code in [:invalid_input, :invalid_workflow]
  end

  test "WK34 acknowledging the handoff of a waiting phase says it did not start" do
    w = world([phase("Build", [])])
    legal = work!(w, "Textos")
    {:ok, _} = update(w, "pedro", w.work_id, %{add_depends_on: [legal]})
    [assignment] = Enum.filter(w.d.handoffs.list(w.d.scope), &(&1.anchor.id == w.work_id))

    cmd = %{request_id: req(), handoff_id: assignment.id}

    assert {:ok, %{waiting: true, hint: _}} =
             Tejente.Knowledge.Handoffs.Application.Acknowledge.run(
               w.d,
               "pedro",
               cmd,
               key("pedro")
             )

    assert %{state: :open} = get!(w, w.work_id)
  end

  test "WK37 a phase sent to its blocked exit leaves who waited for it stuck" do
    w =
      world([
        phase("Ask", blocked_exit: "Rescue", next: "Rescue"),
        phase("Rescue", responsible: %{person: "ana"})
      ])

    after_it = work!(w, "Anunciar", %{depends_on: [w.work_id], assignees: ["ana"]})
    {:ok, _} = update(w, "pedro", w.work_id, %{state: :in_progress})

    assert {:ok, %{case: _}} =
             update(w, "pedro", w.work_id, %{state: :blocked, reason: "No data."})

    assert %{waiting: true} = get!(w, after_it)
    assert Enum.sort(said(w, after_it, "No se puede")) == ["ana", "luis", "marta"]
    assert said(w, after_it, "Ya puedes empezar") == []
  end

  test "WK37 cancelling a case leaves who waited for its open work stuck, once" do
    w = world([phase("Build", [])])
    after_it = work!(w, "Anunciar", %{depends_on: [w.work_id], assignees: ["ana"]})
    cancel = %{request_id: "cancel", id: w.case_id, reason: "Client left"}

    assert {:ok, result} = Cancel.run(w.d, "marta", cancel)
    assert {:ok, ^result} = Cancel.run(w.d, "marta", cancel)
    assert Enum.sort(said(w, after_it, "No se puede")) == ["ana", "luis", "marta"]
  end

  test "WK37 a phase closed rejected stops who waited for it" do
    w = world([phase("Build", [])])
    after_it = work!(w, "Anunciar", %{depends_on: [w.work_id], assignees: ["ana"]})

    assert {:ok, _} = close(w, "pedro", w.work_id, %{outcome: :rejected})
    assert "ana" in said(w, after_it, "No se puede")
  end
end
