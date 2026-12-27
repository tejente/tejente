defmodule Tejente.EventBus.ListenerReconnectTest do
  # R6: Postgres going away for a while (a restart) must not end the processes of the bus: each failed start
  # would count for its supervisor, which gives up after three and takes the node with it.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias Tejente.EventBus.{Notifier, Reaper, TestRepo}
  alias Tejente.EventBus.Test.Outbox

  defmodule Proxy do
    @moduledoc "A door to Postgres that can be closed (connections refused) and opened again on its port."

    def open(port, target) do
      {:ok, listener} = :gen_tcp.listen(port, [:binary, active: false, reuseaddr: true])
      {:ok, port} = :inet.port(listener)
      door = spawn(fn -> receive(do: (:go -> accept(listener, target, []))) end)
      :ok = :gen_tcp.controlling_process(listener, door)
      send(door, :go)
      {door, port}
    end

    # its sockets close with their owner
    def close(door) do
      ref = Process.monitor(door)
      Process.exit(door, :kill)
      receive(do: ({:DOWN, ^ref, _, _, _} -> :ok))
    end

    defp accept(listener, target, pairs) do
      pairs =
        case :gen_tcp.accept(listener, 10) do
          {:ok, client} ->
            {host, port} = target
            {:ok, server} = :gen_tcp.connect(host, port, [:binary, active: true])
            :ok = :inet.setopts(client, active: true)
            [{client, server}, {server, client} | pairs]

          {:error, :timeout} ->
            pairs
        end

      accept(listener, target, forward(pairs))
    end

    defp forward(pairs) do
      receive do
        {:tcp, from, data} ->
          with {_, to} <- List.keyfind(pairs, from, 0), do: :gen_tcp.send(to, data)
          forward(pairs)

        {:tcp_closed, from} ->
          with {_, to} <- List.keyfind(pairs, from, 0), do: :gen_tcp.close(to)
          forward(Enum.reject(pairs, fn {a, b} -> from in [a, b] end))
      after
        0 -> pairs
      end
    end
  end

  defmodule DownRepo do
    @moduledoc "A repo whose database does not answer."
    def query!(_sql, _params \\ []),
      do: raise(DBConnection.ConnectionError, "connection not available")
  end

  defmodule DownOutbox do
    @moduledoc false
    def config,
      do: %{
        repo: Tejente.EventBus.ListenerReconnectTest.DownRepo,
        prefix: "event_bus_test",
        prune_after_s: 1,
        retain_events_s: 1,
        prune_batch: 1
      }
  end

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(TestRepo, shared: true)

    on_exit(fn ->
      Application.delete_env(:tejente_event_bus, :direct_database_url)
      Ecto.Adapters.SQL.Sandbox.stop_owner(owner)
    end)
  end

  test "R6 the notifier outlives a Postgres that refuses connections and then listens again" do
    c = TestRepo.config()
    target = {String.to_charlist(c[:hostname]), c[:port]}
    {door, port} = Proxy.open(0, target)

    Application.put_env(
      :tejente_event_bus,
      :direct_database_url,
      "ecto://#{c[:username]}:#{c[:password]}@127.0.0.1:#{port}/#{c[:database]}"
    )

    start_supervised!(
      {Registry, keys: :duplicate, name: Tejente.EventBus.Supervisor.registry(Outbox)}
    )

    {:ok, _} = Registry.register(Tejente.EventBus.Supervisor.registry(Outbox), :consumers, nil)
    notifier = start_supervised!({Notifier, Outbox})

    notify(c)
    assert_receive :wake, 2_000

    capture_log(fn ->
      Proxy.close(door)
      Process.sleep(1_500)
      assert Process.alive?(notifier)

      {door, _port} = Proxy.open(port, target)
      assert eventually_woken?(c, 30)
      assert Process.alive?(notifier)
      stop_supervised!(Notifier)
      Proxy.close(door)
    end)
  end

  test "R6 the reaper outlives a database error and tries again at its next tick" do
    log =
      capture_log(fn -> assert {:noreply, DownOutbox} = Reaper.handle_info(:tick, DownOutbox) end)

    assert log =~ "connection not available"
  end

  # Outside the sandbox: a notification leaves when its transaction commits.
  defp notify(config) do
    {:ok, conn} =
      Postgrex.start_link(Keyword.take(config, ~w(hostname port username password database)a))

    Postgrex.query!(conn, "SELECT pg_notify('event_bus_test_domain_events', '')", [])
    GenServer.stop(conn)
  end

  defp eventually_woken?(_config, 0), do: false

  defp eventually_woken?(config, tries) do
    notify(config)

    receive do
      :wake -> true
    after
      200 -> eventually_woken?(config, tries - 1)
    end
  end
end
