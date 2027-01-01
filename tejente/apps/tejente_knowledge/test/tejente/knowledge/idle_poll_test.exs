defmodule Tejente.Knowledge.IdlePollTest do
  # PF12: the poll of a network asks first whether there is something to do, over in-memory adapters.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Handoffs.Application.Send
  alias Tejente.Knowledge.Pending.Application.{ApplyChanges, Pending, Sources}
  alias Tejente.Knowledge.Test.InMemory.{Clock, TrayStore}

  @area "building-solutions"
  @key %{
    key: "claude",
    key_id: "k-claude",
    permissions: Enum.map(Sources.all(), & &1.permission())
  }

  defmodule Broken do
    @moduledoc false
    def list(_, _), do: raise("broken")
  end

  # a world with the tray of `ana` built and nothing waiting
  defp world(prepare \\ fn _ -> :ok end) do
    w = Tejente.Knowledge.Test.Fixture.setup([])
    w = %{w | d: %{w.d | trays: TrayStore}}
    prepare.(w)
    {:ok, _} = Pending.run(w.d, "ana", %{}, @key)
    {:ok, %{failed: []}} = ApplyChanges.run(w.d)
    w
  end

  defmodule Importing do
    @moduledoc false
    def status(_), do: :importing
  end

  defmodule Open do
    @moduledoc false
    def status(_), do: :active
  end

  # the poll, telling whether it loaded the configuration (the deps)
  defp poll(w, d \\ nil, status \\ Open) do
    test = self()

    load = fn ->
      send(test, :loaded)
      d || w.d
    end

    ApplyChanges.poll(w.d.scope, TrayStore, status, w.d.clock.now(w.d.scope), load)
  end

  defp stored(w),
    do: w.d.scope |> TrayStore.items("k-claude") |> Enum.map(&{&1.type, &1.id}) |> Enum.sort()

  defp handoff(w) do
    cmd = %{request_id: req(), to: "ana", area: @area, text: "Please look at zone B."}
    {:ok, sent} = Send.run(w.d, "pedro", cmd, %{key: "muse", key_id: "k-muse"})
    sent.handoff_id
  end

  defp expiring_claim(w) do
    now = w.d.clock.now(w.d.scope)

    active_claim(w,
      area: @area,
      text: "The sealant is polyurethane.",
      valid_until: DateTime.add(now, 30 * 86_400)
    )
  end

  test "PF12 NI2 a network still being imported loads nothing, and what waits goes on waiting" do
    w = world()
    handoff(w)

    assert poll(w, nil, Importing) == :idle
    refute_received :loaded
    assert {:ok, %{written: 1}} = poll(w)
  end

  test "PF12 with nothing waiting the poll loads no configuration" do
    w = world()

    assert poll(w) == :idle
    refute_received :loaded
  end

  test "PF12 a change waiting is computed at the same poll" do
    w = world()
    id = handoff(w)

    assert {:ok, %{written: 1, failed: []}} = poll(w)
    assert_received :loaded
    assert stored(w) == [handoff: id]
    assert poll(w) == :idle
  end

  test "PF12 a tray not ready is built at the same poll" do
    w = world()
    :ok = TrayStore.mark_stale(w.d.scope, "k-claude")

    assert {:ok, %{written: 1}} = poll(w)
    assert_received :loaded
    assert %{ready: true} = TrayStore.get(w.d.scope, "k-claude")
  end

  test "PF12 a tray that failed is tried again at the next poll" do
    w = world()
    id = handoff(w)

    assert {:ok, %{failed: [{"k-claude", _}]}} = poll(w, %{w.d | handoffs: Broken})
    assert %{ready: false} = TrayStore.get(w.d.scope, "k-claude")

    assert {:ok, %{failed: []}} = poll(w)
    assert stored(w) == [handoff: id]
  end

  test "PF12 an instant that has passed is computed at the next poll, and not before" do
    w = world()
    claim = expiring_claim(w)
    {:ok, _} = poll(w)
    assert stored(w) == []

    Clock.advance_days(w.env, 15)
    assert poll(w) == :idle

    # inside the 14 days of warning: no event tells it
    Clock.advance_days(w.env, 2)
    assert {:ok, %{changes: 0, written: 1}} = poll(w)
    assert stored(w) == [expiring: claim]
    assert poll(w) == :idle
  end

  test "PF12 an instant already past when the tray was built does not keep the poll busy" do
    w = world()
    now = w.d.clock.now(w.d.scope)
    tray = TrayStore.get(w.d.scope, "k-claude")
    past = DateTime.add(now, -3600)
    :ok = TrayStore.put(w.d.scope, %{tray | due_at: past, verified_at: now}, [], [])

    assert poll(w) == :idle
    refute_received :loaded
  end
end
