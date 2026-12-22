defmodule TejenteWeb.Test.Instance do
  @moduledoc """
  A second server (CU32): a VM of its own, started with `:peer` and talking to the test over its standard
  input, so it needs no distribution. It takes the configuration of this VM with the changes given, and has
  its own processes (`TransferGate` among them), memory and local folders; only the database and the bucket
  are shared. It ends with this VM at the latest.
  """
  @skipped [:kernel, :stdlib, :mix, :ex_unit, :hex]
  # few connections: two test processes of this size must fit in the server with their second VMs
  @pools [
    {:tejente_networks, Tejente.Networks.Shared.Infrastructure.Repo, 2},
    {:tejente_knowledge, Tejente.Knowledge.Shared.Infrastructure.Repo, 3},
    {:tejente_accounts, Tejente.Accounts.Shared.Infrastructure.Repo, 2}
  ]

  @doc "Starts a server with `changes` (`[{app, key, value}]`): `%{peer:, port:, os_pid:}`."
  def start(changes) do
    {:ok, peer, _node} = :peer.start(%{connection: :standard_io, wait_boot: 60_000})
    :ok = call(peer, :code, :add_pathsa, [:code.get_path()])
    :ok = call(peer, Application, :put_all_env, [environment(changes), [persistent: true]])
    {:ok, _} = call(peer, Application, :ensure_all_started, [:tejente_web])

    %{peer: peer, port: call(peer, __MODULE__, :serve, []), os_pid: call(peer, System, :pid, [])}
  end

  @doc "Stops the server, if it is still there."
  def stop(%{peer: peer}) do
    if Process.alive?(peer), do: :peer.stop(peer)
  catch
    _, _ -> :ok
  end

  @doc "Kills the process of the server, as a machine that goes away: nothing of it runs afterwards."
  def kill(%{os_pid: os_pid}) do
    {_, 0} = System.cmd("kill", ["-9", os_pid])
    :ok
  end

  defp call(peer, module, function, args), do: :peer.call(peer, module, function, args, 60_000)

  defp environment(changes) do
    env =
      for {app, _, _} <- Application.loaded_applications(), app not in @skipped, into: %{} do
        {app, Map.new(Application.get_all_env(app))}
      end

    pools =
      for {app, repo, size} <- @pools do
        config =
          env[app][repo]
          |> Keyword.put(:pool, DBConnection.ConnectionPool)
          |> Keyword.put(:pool_size, size)

        {app, repo, config}
      end

    changes = pools ++ changes

    changes
    |> Enum.reduce(env, fn {app, key, value}, env ->
      Map.update(env, app, %{key => value}, &Map.put(&1, key, value))
    end)
    |> Enum.map(fn {app, values} -> {app, Map.to_list(values)} end)
  end

  @doc false
  # In the second server: serves on a port of its own from a process that outlives the call.
  def serve do
    caller = self()

    spawn(fn ->
      {:ok, server} = Bandit.start_link(plug: TejenteWeb.Endpoint, port: 0, ip: :loopback)
      {:ok, {_ip, port}} = ThousandIsland.listener_info(server)
      send(caller, {:serving, port})
      Process.sleep(:infinity)
    end)

    receive do
      {:serving, port} -> port
    end
  end

  @doc """
  An HTTP client of S3 that stops at its first read while `hold` is in the folder of
  `config :tejente_web, :test_hold`, says so in `holding`, and goes on when `release` is there.
  """
  def held_request(method, request, options, extra) do
    dir = Application.get_env(:tejente_web, :test_hold)

    if method == :get and File.exists?(Path.join(dir, "hold")) do
      File.write!(Path.join(dir, "holding"), "")
      wait_for(Path.join(dir, "release"), 3000)
    end

    :httpc.request(method, request, options, extra)
  end

  @doc "Waits until `path` exists, 20 ms at a time."
  def wait_for(path, left \\ 1500) do
    cond do
      File.exists?(path) ->
        :ok

      left == 0 ->
        raise "#{path} never appeared"

      true ->
        Process.sleep(20)
        wait_for(path, left - 1)
    end
  end
end
