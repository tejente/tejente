defmodule Tejente.Knowledge.WorkClaimTest do
  @moduledoc "WK17, WK19–WK22 (SPRINT-060): the agent of an assignment and the claim of a work under a lease."
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Handoffs.Application.{Acknowledge, Inbox, Send}
  alias Tejente.Knowledge.Pending.Application.{ApplyChanges, Pending, Sources}
  alias Tejente.Knowledge.Test.InMemory.{Env, TrayStore}
  alias Tejente.Knowledge.Work.Application.{Close, Create, Get, Search, Update}
  alias Tejente.Knowledge.Work.Domain.Work

  # two agents of ana, both offered
  @a %{key: "agent-a", key_id: "k-a", available: ["k-a", "k-b"]}
  @b %{key: "agent-b", key_id: "k-b", available: ["k-a", "k-b"]}
  @agent_a %{id: "k-a", name: "agent-a"}
  @agent_b %{id: "k-b", name: "agent-b"}
  @muse %{key: "muse", key_id: "k-muse"}
  @all Enum.map(Sources.all(), & &1.permission())
  @at ~U[2026-12-10 10:00:00.000Z]

  defp world do
    w = Tejente.Knowledge.Test.Fixture.setup(now: @at)
    %{w | d: %{w.d | trays: TrayStore}}
  end

  defp later(w, minutes), do: Env.update(w.env, &%{&1 | clock: DateTime.add(@at, minutes * 60)})

  defp create(w, fields \\ %{}) do
    cmd =
      Map.merge(
        %{request_id: req(), area: "projects", title: "Tarea", assignees: ["ana"]},
        fields
      )

    Create.run(w.d, "pedro", cmd, @muse)
  end

  defp created(w, fields \\ %{}) do
    {:ok, %{work_id: id}} = create(w, fields)
    id
  end

  defp update(w, id, fields, opts \\ %{}, actor \\ "ana"),
    do: Update.run(w.d, actor, Map.merge(%{request_id: req(), id: id}, fields), opts)

  defp start(w, id, key), do: update(w, id, %{state: :in_progress}, key)

  defp close(w, id, opts, actor \\ "ana") do
    cmd = %{request_id: req(), id: id, outcome: :done, reason: "Hecho"}
    Close.run(w.d, actor, cmd, opts)
  end

  defp get(w, id) do
    {:ok, work} = Get.run(w.d, "ana", %{id: id})
    work
  end

  defp stored(w, id), do: w.d.work.get(w.d.scope, id)

  defp pending(w, key, permissions \\ @all) do
    {:ok, %{groups: groups}} =
      Pending.run(w.d, "ana", %{}, Map.put(key, :permissions, permissions))

    for group <- groups, item <- group.items, do: {item.type, item.id}
  end

  defp works_pending(w, key), do: for({:work, id} <- pending(w, key), do: id)

  defp apply!(w) do
    {:ok, %{failed: []}} = ApplyChanges.run(w.d)
    w
  end

  defp tray(w, key),
    do: w.d.scope |> TrayStore.items(key.key_id) |> Enum.map(&{&1.type, &1.id})

  # the first call of a key asks for its tray; the process builds it
  defp with_trays(w) do
    pending(w, @a)
    pending(w, @b)
    apply!(w)
  end

  defp assignment_handoff(w, key) do
    {:ok, %{handoffs: [h]}} = Inbox.run(w.d, "ana", %{}, key)
    h
  end

  defp ack(w, handoff_id, key),
    do: Acknowledge.run(w.d, "ana", %{request_id: req(), handoff_id: handoff_id}, key)

  describe "the agent of an assignment (WK17)" do
    test "WK17 the handoff of the assignment waits only for the assigned agent" do
      w = world()
      id = created(w, %{agent: @agent_a})

      assert %{pending: true, agent: "agent-a"} = assignment_handoff(w, @a)
      assert %{pending: false} = assignment_handoff(w, @b)
      assert [%{assignee: "ana", agent: @agent_a}] = get(w, id).assignee_agents
    end

    test "WK17 agent needs exactly one assignee" do
      w = world()

      for assignees <- [[], ["ana", "luis"]] do
        assert {:error, %{code: :invalid_input}} =
                 create(w, %{assignees: assignees, agent: @agent_a})
      end

      id = created(w)

      assert {:error, %{code: :invalid_input}} =
               update(w, id, %{agent: @agent_a}, @muse, "pedro")
    end

    test "WK17 another agent sends a new handoff and omitting it leaves it" do
      w = world()
      id = created(w, %{agent: @agent_a})
      later(w, 1)

      assert {:ok, %{changed: [:agent], reassigned: ["ana"], handoffs: [%{status: :sent}]}} =
               update(w, id, %{assign: ["ana"], agent: @agent_b}, @muse, "pedro")

      assert [%{agent: @agent_b}] = get(w, id).assignee_agents
      assert works_pending(w, @b) == [id]
      # the old handoff does not wait for who lost the work
      assert pending(w, @a) == []

      assert {:ok, %{changed: [], handoffs: []}} =
               update(w, id, %{assign: ["ana"]}, @muse, "pedro")

      assert [%{agent: @agent_b}] = get(w, id).assignee_agents
    end

    test "WK20 an agent no longer offered restricts nothing" do
      w = world()
      id = created(w, %{agent: @agent_a})
      only_b = %{@b | available: ["k-b"]}

      assert works_pending(w, only_b) == [id]
      assert {:ok, _} = start(w, id, only_b)
    end

    test "WK20 an unclaimed work given to an agent is not started by another, nor by another person" do
      w = world()
      id = created(w, %{agent: @agent_a})

      assert {:error, %{code: :work_reserved, message: message}} = start(w, id, @b)
      assert message =~ "agent-a"

      assert {:error, %{code: :work_reserved}} =
               update(w, id, %{state: :in_progress}, @muse, "pedro")

      assert {:ok, _} = start(w, id, @a)
    end
  end

  describe "the claim (WK19, WK20)" do
    test "WK20 the holder is named to the others, who cannot move or close it; editing text is free" do
      w = world()
      id = created(w)
      assert {:ok, %{changed: [:state]}} = start(w, id, @a)

      for attempt <- [start(w, id, @b), update(w, id, %{state: :open}, @b), close(w, id, @b)] do
        assert {:error, %{code: :work_claimed, message: message}} = attempt
        assert message =~ "agent-a"
        assert message =~ "2026-12-10T11:00:00"
      end

      assert {:ok, _} = update(w, id, %{title: "Otro texto"}, @b)
      assert %{claim: %{agent: "agent-a", by: "ana"}, state: :in_progress} = get(w, id)
      # the change of state says who took it
      assert claims_in_history(w, id) == []
    end

    test "WK19 an update of the holder moves the expiry forward, the others' do not" do
      w = world()
      id = created(w, %{lease_minutes: 30})
      {:ok, _} = start(w, id, @a)
      assert stored(w, id).claim.expires_at == DateTime.add(@at, 30 * 60)

      later(w, 10)
      {:ok, _} = update(w, id, %{title: "Sigo"}, @b)
      assert stored(w, id).claim.expires_at == DateTime.add(@at, 30 * 60)

      {:ok, _} = update(w, id, %{title: "Sigo yo"}, @a)
      assert stored(w, id).claim.expires_at == DateTime.add(@at, 40 * 60)
    end

    test "WK19 open, blocked, close, unassign and another agent release the claim" do
      releases = [
        fn w, id -> update(w, id, %{state: :open}, @a) end,
        fn w, id -> update(w, id, %{state: :blocked, reason: "espero"}, @a) end,
        fn w, id -> close(w, id, @a) end,
        fn w, id -> update(w, id, %{unassign: ["ana"]}, @muse, "pedro") end,
        fn w, id -> update(w, id, %{assign: ["ana"], agent: @agent_b}, @muse, "pedro") end
      ]

      for release <- releases do
        w = world()
        id = created(w)
        {:ok, _} = start(w, id, @a)
        assert {:ok, _} = release.(w, id)
        assert stored(w, id).claim == nil
      end
    end

    test "WK20 the person on the web moves and closes a claimed work, and claims nothing" do
      w = world()
      id = created(w)
      {:ok, _} = start(w, id, @a)

      assert {:ok, _} = update(w, id, %{state: :blocked, reason: "paro"})
      assert {:ok, _} = update(w, id, %{state: :in_progress})
      assert stored(w, id).claim == nil

      {:ok, _} = start(w, id, @a)
      assert {:ok, %{state: :done}} = close(w, id, %{})
    end

    test "WK19 the lease is 60 minutes by default and from 5 to 10080" do
      w = world()
      assert get(w, created(w)).lease_minutes == 60

      for minutes <- [5, 10_080] do
        assert get(w, created(w, %{lease_minutes: minutes})).lease_minutes == minutes
      end

      id = created(w)

      for minutes <- [4, 10_081, "60"] do
        assert {:error, %{code: :invalid_input}} = create(w, %{lease_minutes: minutes})
        assert {:error, %{code: :invalid_input}} = update(w, id, %{lease_minutes: minutes})
      end

      assert {:ok, %{changed: [:lease_minutes]}} = update(w, id, %{lease_minutes: 15})
    end

    test "WK19 acknowledging the assignment handoff claims the work for that key" do
      w = world()
      id = created(w)
      handoff = assignment_handoff(w, @a)

      assert {:ok, _} = ack(w, handoff.handoff_id, @a)
      assert %{state: :in_progress, claim: %{agent: "agent-a"}} = get(w, id)
      assert {:error, %{code: :work_claimed}} = start(w, id, @b)
    end

    test "WK19 it also claims a work already in progress that nobody holds" do
      w = world()
      id = created(w)
      {:ok, _} = update(w, id, %{state: :in_progress})

      assert {:ok, _} = ack(w, assignment_handoff(w, @b).handoff_id, @b)
      assert %{claim: %{agent: "agent-b"}} = get(w, id)
    end

    test "WK21 acknowledging the handoff of a work another key holds leaves it as it is" do
      w = world()
      id = created(w)
      handoff = assignment_handoff(w, @b)
      {:ok, _} = start(w, id, @a)
      before = stored(w, id)

      assert {:ok, %{status: :acknowledged}} = ack(w, handoff.handoff_id, @b)
      assert stored(w, id) == before
    end
  end

  describe "keys never offered, lapsed leases and reassignments (WK19, WK20)" do
    @hidden %{key: "hidden", key_id: "k-hidden", available: ["k-a", "k-b"]}

    test "WK20 the claim of a key never offered holds against the offered ones" do
      w = world()
      id = created(w)
      {:ok, _} = start(w, id, @hidden)

      assert {:error, %{code: :work_claimed, message: message}} = start(w, id, @b)
      assert message =~ "hidden"
      assert works_pending(w, @b) == []
      assert works_pending(w, @hidden) == [id]
    end

    test "WK20 the claim of a key offered when it took it, and no longer, holds nothing" do
      w = world()
      id = created(w)
      {:ok, _} = start(w, id, @a)
      only_b = %{@b | available: ["k-b"]}

      assert works_pending(w, only_b) == [id]
      assert {:ok, %{changed: [:claim]}} = start(w, id, only_b)
    end

    test "WK20 a revoked agent does not keep another person from starting the work" do
      w = world()
      id = created(w, %{agent: @agent_a})
      pedro = fn offered -> Map.put(@muse, :offered, offered) end
      take = &update(w, id, %{state: :in_progress}, &1, "pedro")

      assert {:error, %{code: :work_reserved}} = take.(pedro.(["k-a"]))
      assert {:ok, _} = take.(pedro.(["k-b"]))
    end

    test "WK19 an update after the lease lapsed does not revive it" do
      w = world()
      id = created(w)
      {:ok, _} = start(w, id, @a)
      expired = stored(w, id).claim.expires_at
      later(w, 61)

      {:ok, _} = update(w, id, %{title: "Sigo"}, @a)
      assert stored(w, id).claim.expires_at == expired
      assert get(w, id).claim == nil
      assert works_pending(w, @b) == [id]

      assert {:ok, %{changed: [:claim]}} = start(w, id, @a)
      assert get(w, id).claim.agent == "agent-a"
      assert [%{detail: %{key: "agent-a"}}] = claims_in_history(w, id)
    end

    test "WK20 another key cannot reassign the holder and take the work in one call" do
      w = world()

      {:ok, %{work_id: id}} =
        Create.run(
          w.d,
          "ana",
          %{request_id: req(), area: "projects", title: "Mía", assignees: ["ana"]},
          @a
        )

      {:ok, _} = start(w, id, @a)
      before = stored(w, id)

      for change <- [%{assign: ["ana"], agent: @agent_b}, %{unassign: ["ana"]}] do
        attempt = update(w, id, Map.put(change, :state, :in_progress), @b)
        assert {:error, %{code: :work_claimed}} = attempt
      end

      assert stored(w, id) == before

      assert {:ok, _} = update(w, id, %{unassign: ["ana"]}, @b)
      assert stored(w, id).claim == nil
    end

    test "WK19 only the handoff of the assignment claims the work" do
      w = world()
      id = created(w)

      {:ok, %{handoff_id: other}} =
        Send.run(
          w.d,
          "pedro",
          %{request_id: req(), to: "ana", work_id: id, text: "Mira esto"},
          @muse
        )

      assert {:ok, _} = ack(w, other, @a)
      assert %{state: :in_progress, claim: nil} = get(w, id)
      assert {:ok, _} = ack(w, other_handoff(w, id), @b)
      assert %{claim: nil} = get(w, id)
    end
  end

  describe "pending (WK21)" do
    test "WK21 the first to start it takes it off the other's pending, from the tray too" do
      w = world()
      id = created(w)
      with_trays(w)
      assert {:work, id} in tray(w, @b)
      assert works_pending(w, @b) == [id]

      {:ok, _} = start(w, id, @a)
      # read before the process applies the change, and after
      assert pending(w, @b) == []
      apply!(w)
      assert tray(w, @b) == []
      assert pending(w, @b) == []
      assert works_pending(w, @a) == [id]
      assert length(Search.run(w.d, "ana", %{}) |> elem(1) |> Map.fetch!(:works)) == 1
    end

    test "WK21 after the lease it comes back to the other key, from the tray and from a direct read" do
      w = world()
      id = created(w)
      with_trays(w)
      {:ok, _} = start(w, id, @a)
      apply!(w)
      assert pending(w, @b) == []
      assert w.d.trays.get(w.d.scope, "k-b").due_at == DateTime.add(@at, 3600)

      later(w, 61)
      # direct: the tray is past its date
      assert works_pending(w, @b) == [id]
      assert get(w, id).claim == nil
      assert get(w, id).state == :in_progress
      # and the tray built again
      apply!(w)
      assert {:work, id} in tray(w, @b)

      assert {:ok, %{changed: [:claim]}} = start(w, id, @b)
      assert [%{detail: %{key: "agent-b"}}] = claims_in_history(w, id)
      assert get(w, id).claim.agent == "agent-b"
      assert {:error, %{code: :work_claimed}} = start(w, id, @a)
    end
  end

  describe "a work stored before (WK22)" do
    test "WK22 has no agent and no claim, a lease of 60, and can be claimed" do
      w = world()
      id = created(w)
      work = stored(w, id)

      old =
        work
        |> Map.from_struct()
        |> Map.drop([:claim, :lease_minutes])
        |> Map.update!(:assignees, fn list -> Enum.map(list, &Map.delete(&1, :agent)) end)

      restored =
        %{
          "$s" => Atom.to_string(Work),
          "f" => Map.new(old, fn {k, v} -> {Atom.to_string(k), codec().encode(v)} end)
        }
        |> codec().decode()

      assert %{claim: nil, lease_minutes: 60} = restored
      :ok = w.d.work.save(w.d.scope, restored)

      assert %{assignee_agents: [], claim: nil, lease_minutes: 60} = get(w, id)
      assert works_pending(w, @b) == [id]
      assert {:ok, _} = start(w, id, @b)
    end
  end

  defp codec, do: Tejente.Knowledge.Shared.Infrastructure.Codec

  # a second handoff about the work, sent once it is already in progress
  defp other_handoff(w, id) do
    cmd = %{request_id: req(), to: "ana", work_id: id, text: "Otra cosa"}
    {:ok, %{handoff_id: handoff}} = Send.run(w.d, "pedro", cmd, @muse)
    handoff
  end

  defp claims_in_history(w, id),
    do: w |> get(id) |> Map.fetch!(:history) |> Enum.filter(&(&1.kind == :claimed))
end
