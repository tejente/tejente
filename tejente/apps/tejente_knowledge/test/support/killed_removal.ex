defmodule Tejente.Knowledge.Test.KilledRemoval do
  @moduledoc """
  A removal of the local copy in a VM of its own (`:peer`), killed with `kill -9` at a step of the deletion, as
  a machine that goes away: nothing of it runs afterwards. It takes the configuration of this VM, with real
  connections, and the database and S3 of the test.
  """
  alias Tejente.Knowledge.Infrastructure.VaultMigration
  alias Tejente.Knowledge.Shared.Infrastructure.Repo

  @doc "Runs the removal and returns once the VM has died at the `n`th `step`."
  def run(networks, dir, step, n) do
    {:ok, peer, _} = :peer.start(%{connection: :standard_io, wait_boot: 60_000})
    :ok = :peer.call(peer, :code, :add_pathsa, [:code.get_path()])
    {:ok, _} = :peer.call(peer, :application, :ensure_all_started, [:elixir])
    :ok = :peer.call(peer, Application, :put_all_env, [environment(), [persistent: true]])
    monitor = Process.monitor(peer)

    try do
      answer = :peer.call(peer, __MODULE__, :remove, [networks, dir, step, n], 60_000)
      raise "the removal ended without being killed: #{inspect(answer)}"
    catch
      :exit, _ -> :ok
    end

    receive do
      {:DOWN, ^monitor, _, _, _} -> :ok
    after
      10_000 -> :peer.stop(peer)
    end

    wait_until_free(250)
  end

  @doc false
  def remove(networks, dir, step, n) do
    for app <- [:logger, :tzdata, :inets, :ssl, :ecto_sql, :postgrex],
        do: {:ok, _} = Application.ensure_all_started(app)

    {:ok, _} = Repo.start_link()

    on_step = fn
      ^step, %{n: ^n} -> System.cmd("kill", ["-9", System.pid()])
      _, _ -> :ok
    end

    VaultMigration.remove_local(networks, confirm: true, dir: dir, on_step: on_step)
  end

  # Postgres lets the lock of the killed process go when it sees its connection gone
  defp wait_until_free(0), do: raise("the lock of the killed removal was never released")

  defp wait_until_free(left) do
    %{rows: rows} =
      Repo.query!(
        "SELECT 1 FROM pg_locks WHERE locktype = 'advisory' AND granted " <>
          "AND database = (SELECT oid FROM pg_database WHERE datname = current_database())",
        []
      )

    if rows != [] do
      Process.sleep(20)
      wait_until_free(left - 1)
    end

    :ok
  end

  defp environment do
    for {app, _, _} <- Application.loaded_applications(),
        app not in [:kernel, :stdlib, :mix, :ex_unit, :hex] do
      {app, Enum.map(Application.get_all_env(app), &real_pool/1)}
    end
  end

  defp real_pool({key, value}) do
    if Keyword.keyword?(value) and value[:pool] == Ecto.Adapters.SQL.Sandbox,
      do: {key, Keyword.merge(value, pool: DBConnection.ConnectionPool, pool_size: 3)},
      else: {key, value}
  end
end
