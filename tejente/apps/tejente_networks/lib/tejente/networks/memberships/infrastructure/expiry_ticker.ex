defmodule Tejente.Networks.Memberships.Infrastructure.ExpiryTicker do
  @moduledoc """
  Periodic tick for `ExpireRoles` (SPRINT-030): one supervised GenServer per node, ticking with
  `Process.send_after` as ADR-033. The interval comes from
  `config :tejente_networks, #{inspect(__MODULE__)}, interval: ms`; 0 turns it off. A failure is logged: the
  access itself never depends on this.

  One node sweeps at a time: the tick takes `pg_try_advisory_xact_lock` inside a transaction, so it needs
  no session state and works behind a `transaction` pooler. That transaction holds nothing but the lock.
  The sweep runs in a task, on a connection of its own, so each network still commits on its own and a
  failure in one rolls back none of the earlier ones (inside the lock transaction, `ExpireRoles`'
  transactions would only join it). A tick therefore uses two connections of the pool.

  The lock is released when the transaction ends (commit, error or a lost connection), and another node
  may then sweep at any later moment: safe because the sweep is idempotent.
  """
  use GenServer

  require Logger

  alias Tejente.Networks.Memberships.Application.ExpireRoles
  alias Tejente.Networks.Shared.Infrastructure.Repo

  @interval_key __MODULE__

  def start_link(opts \\ []),
    do: GenServer.start_link(__MODULE__, opts, name: Keyword.get(opts, :name, __MODULE__))

  @doc "The configured interval (ms), 0 when off."
  def interval, do: Application.get_env(:tejente_networks, @interval_key, [])[:interval] || 0

  @doc "The advisory lock key of the sweep, the same on every node."
  def lock_key, do: :erlang.phash2({"networks.expiry", :expire_roles}, 2_147_483_647)

  @doc "Runs one sweep (tests call it directly); never raises."
  def tick do
    logging_failures(fn ->
      # No time limit: the lock is held as long as the sweep lasts, each of its queries has its own.
      Repo.transaction(
        fn ->
          if try_lock(), do: sweep_apart()
        end,
        timeout: :infinity
      )
    end)

    :ok
  end

  # In a task, so it runs on a connection of its own and not inside the transaction of the lock.
  defp sweep_apart do
    fn -> logging_failures(fn -> ExpireRoles.run(%{}) end) end
    |> Task.async()
    |> Task.await(:infinity)
  end

  defp logging_failures(fun) do
    fun.()
  rescue
    error ->
      Logger.error("expire_roles failed: " <> Exception.format(:error, error, __STACKTRACE__))
  catch
    kind, reason -> Logger.error("expire_roles failed: #{inspect({kind, reason})}")
  end

  @impl true
  def init(opts) do
    interval = Keyword.get(opts, :interval, interval())
    if interval > 0, do: schedule(interval)
    {:ok, %{interval: interval}}
  end

  @impl true
  def handle_info(:tick, %{interval: interval} = state) do
    tick()
    if interval > 0, do: schedule(interval)
    {:noreply, state}
  end

  defp schedule(interval), do: Process.send_after(self(), :tick, interval)

  # Held until the transaction of the tick ends; there is nothing to unlock. The connection is idle in
  # that transaction while the sweep works, so no idle limit of the server may cut it.
  defp try_lock do
    Repo.query!("SET LOCAL idle_in_transaction_session_timeout = 0")
    [[got]] = Repo.query!("SELECT pg_try_advisory_xact_lock($1::bigint)", [lock_key()]).rows
    got
  end
end
