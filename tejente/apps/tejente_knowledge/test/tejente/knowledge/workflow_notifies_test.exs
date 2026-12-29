defmodule Tejente.Knowledge.WorkflowNotifiesTest do
  # XN1-XN3 (SPRINT-149, ADR-142): the external systems a version of a workflow tells.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.NoticesWorld

  alias Tejente.Knowledge.ExternalSystems.Application.Disable
  alias Tejente.Knowledge.Pending.Application.{Pending, Sources}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory.Administrators
  alias Tejente.Knowledge.Workflows.Application.{Get, Systems}
  alias Tejente.Shared.Actor

  setup do
    w = Fixture.setup()
    system!(w, "extsys_a")
    w
  end

  defp get!(w, id, who \\ "pedro") do
    {:ok, view} = Get.run(w.d, who, %{id: id})
    view
  end

  # what marta, who approves the area, is told waits
  defp waiting(w) do
    opts =
      Map.merge(key("marta"), %{
        permissions: Enum.map(Sources.all(), & &1.permission()),
        views: true
      })

    {:ok, %{groups: groups}} = Pending.run(w.d, "marta", %{types: [:workflow]}, opts)
    [item] = Enum.flat_map(groups, & &1.items)
    item
  end

  test "XN3 what waits names the systems the version tells, adds and stops telling", w do
    system!(w, "extsys_b")
    system!(w, "extsys_c")

    {:ok, first} =
      propose(w, %{
        notifies: [asks("extsys_a", ["case.started", {"case.advanced", ["Analisis"]}])]
      })

    item = waiting(w)

    assert item.summary =~
             "Data leaves the network: adds System extsys_a (case.started, case.advanced [analisis])"

    assert item.view.systems == [
             %{
               name: "System extsys_a",
               change: :added,
               events: ["case.started", "case.advanced [analisis]"]
             }
           ]

    refute inspect(item) =~ "example.com"
    approve!(w, first.version_id)

    {:ok, second} =
      revise(w, first.workflow_id, %{
        notifies: [asks("extsys_a", ["case.finished"]), asks("extsys_b", ["case.started"])]
      })

    assert Enum.map(waiting(w).view.systems, &{&1.name, &1.change}) == [
             {"System extsys_a", :changed},
             {"System extsys_b", :added}
           ]

    approve!(w, second.version_id)

    # as a version revised by the release before arrives: without them
    {:ok, third} = revise(w, first.workflow_id, %{notifies: []})
    item = waiting(w)
    assert item.summary =~ "No longer tells: System extsys_a, System extsys_b"
    refute item.summary =~ "Data leaves"
    assert Enum.map(item.view.systems, & &1.change) == [:removed, :removed]
    approve!(w, third.version_id)

    {:ok, _} = revise(w, first.workflow_id, %{name: "Delivery 2"})
    item = waiting(w)
    refute Map.has_key?(item.view, :systems)
    refute item.summary =~ "network"
  end

  test "XN3 the summary stays one short line and says how many more systems there are", w do
    ids = for n <- 1..12, do: system!(w, "extsys_long#{n}", name: "A rather long name #{n}")
    events = ["case.started", "case.advanced", "case.blocked", "case.finished"]

    {:ok, _} =
      propose(w, %{
        name: String.duplicate("A very long name of a workflow ", 5),
        notifies: Enum.map(ids, &asks(&1, events))
      })

    item = waiting(w)
    assert String.length(item.summary) <= 160
    assert item.summary =~ "New workflow in projects"
    assert item.summary =~ "Data leaves the network: adds A rather long name 1"
    assert [_, more] = Regex.run(~r/; and (\d+) more$/, item.summary)
    named = Regex.scan(~r/A rather long name \d+/, item.summary)
    assert length(named) + String.to_integer(more) == 12
    assert length(item.view.systems) == 12
  end

  test "XN3 a system whose name does not fit is still said to be told", w do
    system!(w, "extsys_huge", name: String.duplicate("huge name ", 20))
    {:ok, _} = propose(w, %{notifies: [asks("extsys_huge", ["case.started"])]})

    summary = waiting(w).summary
    assert String.length(summary) <= 160
    assert summary =~ "Data leaves the network: 1 system"
  end

  defmodule Counting do
    @moduledoc false
    alias Tejente.Knowledge.Test.InMemory.WorkflowStore

    def get_version(reader, id), do: WorkflowStore.get_version(reader, id)

    def versions(reader, id) do
      send(self(), :versions)
      WorkflowStore.versions(reader, id)
    end

    def list_versions(reader, filter) do
      send(self(), {:list_versions, filter[:states]})
      WorkflowStore.list_versions(reader, filter)
    end
  end

  test "XN3 pending reads the versions in force at once, and only for a change", w do
    {:ok, first} = propose(w, %{notifies: [asks("extsys_a", ["case.started"])]})
    counting = put_in(w.d.workflows, Counting)

    waiting(counting)
    refute_received :versions
    refute_received {:list_versions, [:approved]}

    approve!(w, first.version_id)
    {:ok, _} = revise(w, first.workflow_id, %{notifies: []})

    assert [%{change: :removed}] = waiting(counting).view.systems
    refute_received :versions
    assert_received {:list_versions, [:approved]}
    refute_received {:list_versions, [:approved]}
  end

  test "XN2 an update that keeps a system no longer available says which and to send notifies again",
       w do
    system!(w, "extsys_b")

    created =
      workflow!(w, %{
        notifies: [asks("extsys_a", ["case.started"]), asks("extsys_b", ["case.started"])]
      })

    Administrators.add(w.env, "user-1", "marta", "marta@acme.example")
    {:ok, _} = Disable.run(w.d, %Actor{id: "user-1", kind: :user}, %{id: "extsys_b"})

    assert {:invalid_input, message} =
             message(revise(w, created.workflow_id, %{name: "Delivery 2"}))

    assert message =~ "keeps the notifies of version 1"
    assert message =~ "extsys_b (System extsys_b)"
    assert message =~ "Send notifies again"
    assert message =~ "Available: extsys_a (System extsys_a)"
    refute message =~ "example.com"

    # one that is sent is refused as before
    given = %{notifies: [asks("extsys_b", ["case.started"])]}
    assert {:invalid_input, sent} = message(revise(w, created.workflow_id, given))
    refute sent =~ "keeps the notifies"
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
