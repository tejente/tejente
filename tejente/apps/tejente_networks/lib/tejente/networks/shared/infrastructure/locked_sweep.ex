defmodule Tejente.Networks.Shared.Infrastructure.LockedSweep do
  @moduledoc """
  Runs a background sweep on one node at a time, and logs its failures instead of raising them.

  It takes `pg_try_advisory_xact_lock` inside a transaction, so it needs no session state and works behind a
  `transaction` pooler. That transaction holds nothing but the lock. The sweep runs in a task, on a connection of its
  own, so each network still commits on its own and a failure in one rolls back none of the earlier ones (inside the
  lock transaction, the transactions of the use case would only join it). It therefore uses two connections.

  The lock is released when the transaction ends (commit, error or a lost connection), and another node may then
  sweep at any later moment: the sweep has to be idempotent.
  """
  require Logger

  alias Tejente.Networks.Shared.Infrastructure.Repo

  @doc "The advisory lock key of a sweep, the same on every node."
  def lock_key(name), do: :erlang.phash2({"networks.expiry", name}, 2_147_483_647)

  @spec run(atom(), (-> term())) :: :ok
  def run(name, sweep) do
    # No time limit: the lock is held as long as the sweep lasts, each of its queries has its own.
    logging_failures(name, fn ->
      Repo.transaction(fn -> if_free(name, sweep) end, timeout: :infinity)
    end)

    :ok
  end

  defp if_free(name, sweep), do: if(try_lock(lock_key(name)), do: apart(name, sweep))

  defp apart(name, sweep) do
    fn -> logging_failures(name, sweep) end
    |> Task.async()
    |> Task.await(:infinity)
  end

  defp logging_failures(name, fun) do
    fun.()
  rescue
    error ->
      Logger.error("#{name} failed: " <> Exception.format(:error, error, __STACKTRACE__))
  catch
    kind, reason -> Logger.error("#{name} failed: #{inspect({kind, reason})}")
  end

  # Held until the transaction ends; there is nothing to unlock. The connection is idle in that transaction while
  # the sweep works, so no idle limit of the server may cut it.
  defp try_lock(key) do
    Repo.query!("SET LOCAL idle_in_transaction_session_timeout = 0")
    [[got]] = Repo.query!("SELECT pg_try_advisory_xact_lock($1::bigint)", [key]).rows
    got
  end
end
