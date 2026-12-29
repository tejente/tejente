defmodule Tejente.Knowledge.WorkflowNotifiesTest do
  # XN1-XN3 (SPRINT-149, ADR-142): the external systems a version of a workflow tells.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.NoticesWorld

  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Workflows.Application.{Get, Systems}

  setup do
    w = Fixture.setup()
    system!(w, "extsys_a")
    w
  end

  defp get!(w, id, who \\ "pedro") do
    {:ok, view} = Get.run(w.d, who, %{id: id})
    view
  end

  defp message({:error, %DomainError{code: code, message: message}}), do: {code, message}

  test "XN1 notifies is part of the version: pending until approved, then served with it", w do
    asked = [asks("extsys_a", ["case.started", {"work.closed", ["Analisis"]}])]
    {:ok, created} = propose(w, %{notifies: asked})

    assert [%{system: "extsys_a", name: "System extsys_a", events: events}] =
             get!(w, created.workflow_id).pending.notifies

    assert events == [%{event: "case.started"}, %{event: "work.closed", phases: ["analisis"]}]

    approve!(w, created.version_id)
    assert [%{system: "extsys_a"}] = get!(w, created.workflow_id).notifies
  end

  test "XN1 update keeps what it does not send, replaces what it sends and [] clears it", w do
    system!(w, "extsys_b")
    created = workflow!(w, %{notifies: [asks("extsys_a", ["case.started"])]})
    id = created.workflow_id

    {:ok, second} = revise(w, id, %{name: "Delivery 2"})
    assert [%{system: "extsys_a"}] = get!(w, id).pending.notifies
    approve!(w, second.version_id)

    {:ok, third} = revise(w, id, %{notifies: [asks("extsys_b", ["case.finished"])]})
    assert [%{system: "extsys_b"}] = get!(w, id).pending.notifies
    # the approved one still tells the first until the owner approves
    assert [%{system: "extsys_a"}] = get!(w, id).notifies
    approve!(w, third.version_id)

    {:ok, fourth} = revise(w, id, %{notifies: []})
    approve!(w, fourth.version_id)
    refute Map.has_key?(get!(w, id), :notifies)
  end

  test "XN1 refuses what notifies cannot say, naming it", w do
    for {asked, part} <- [
          {[asks("extsys_a", ["workflow.approved"])], "workflow.approved"},
          {[asks("extsys_a", ["case.nothing"])], "case.nothing"},
          {[asks("extsys_a", [])], "events"},
          {[asks("extsys_a", ["case.started", "case.started"])], "case.started"},
          {[asks("extsys_a", ["case.started"]), asks("extsys_a", ["case.finished"])], "once"},
          {[asks("extsys_a", [{"case.started", ["nope"]}])], "nope"},
          {[asks("extsys_a", [{"case.started", []}])], "phases"}
        ] do
      assert {:invalid_input, message} = message(propose(w, %{notifies: asked}))
      assert message =~ part
    end
  end

  test "XN2 a pending, disabled, unknown or not allowed system is refused alike, with those there are",
       w do
    system!(w, "extsys_pending", pending: true)
    system!(w, "extsys_off", disabled: true)
    system!(w, "extsys_other_area", areas: ["regulations"])

    # one of another network is one this network does not have
    refusals =
      for id <- ~w(extsys_pending extsys_off extsys_other_area extsys_elsewhere) do
        message(propose(w, %{notifies: [asks(id, ["case.started"])]}))
      end

    assert [{:invalid_input, message}] = Enum.uniq(refusals)
    assert message =~ "extsys_a (System extsys_a)"
    for id <- ~w(pending off other_area elsewhere), do: refute(message =~ "extsys_" <> id)
  end

  test "XN2 a system with a change waiting is named by what was confirmed, not by its state", w do
    system!(w, "extsys_changing", areas: ["projects"])

    write(w.d, fn tx ->
      system = w.d.external_systems.get(tx, "extsys_changing")
      draft = %{system.confirmed | url: "https://new.example.com", areas: :all}
      w.d.external_systems.update(tx, %{system | draft: draft})
    end)

    assert {:ok, _} = propose(w, %{notifies: [asks("extsys_changing", ["case.started"])]})
  end

  test "XN3 workflow systems lists id and name of those available in the area, never the address",
       w do
    system!(w, "extsys_off", disabled: true)
    system!(w, "extsys_regs", areas: ["regulations"], name: "Regs")

    assert {:ok, %{systems: systems} = result} = Systems.run(w.d, "pedro", %{area: "projects"})
    assert systems == [%{id: "extsys_a", name: "System extsys_a"}]
    refute inspect(result) =~ "example.com"

    assert {:ok, %{systems: [_, _]}} = Systems.run(w.d, "pedro", %{area: "regulations"})
  end

  test "XN3 workflow systems of an area the actor does not see is area_not_found" do
    w = Fixture.setup()

    assert {:error, %DomainError{code: :area_not_found}} =
             Systems.run(w.d, "pedro", %{area: "nowhere"})
  end
end
