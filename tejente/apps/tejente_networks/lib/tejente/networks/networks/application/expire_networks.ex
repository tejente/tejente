defmodule Tejente.Networks.Networks.Application.ExpireNetworks do
  @moduledoc """
  OR13, OR14: background process that tells the administrators of the networks about to end, and deletes the ones
  whose date came. One server does it at a time (`NetworkExpiryTicker`), so each notice goes out once.

  A notice is sent outside any transaction, and noted after it. The deletion is `DeleteNetwork`'s, plus the event that
  takes the account of who created the network with it. It asks again under the lock of the network: one whose date
  was put off meanwhile stays. What fails in one network does not stop the others, and is tried in the next round.

  Answers `{:ok, %{notified: ids, waiting: ids, deleted: ids, failed: [{id, reason}]}}`: `waiting` could not be told.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Networks.Networks.Application.Removal
  alias Tejente.Networks.Networks.Domain.{Expiry, Network, NetworkId}

  @impl true
  def run(_input, deps \\ deps()) do
    done = Enum.map(deps.expiries.list(), &{&1.network_id, attempt(&1.network_id, deps)})
    ids = fn what -> for {id, ^what} <- done, do: id end

    {:ok,
     %{
       notified: ids.(:notified),
       waiting: ids.(:waiting),
       deleted: ids.(:deleted),
       failed: for({id, {:failed, reason}} <- done, do: {id, reason})
     }}
  end

  defp attempt(network, deps) do
    one(network, deps)
  rescue
    error -> {:failed, Exception.format(:error, error, __STACKTRACE__)}
  end

  # read again: the ones before may have taken their time
  defp one(network, deps) do
    now = deps.clock.utc_now()

    with %Expiry{} = expiry <- deps.expiries.get(network) do
      case Expiry.step(expiry, now) do
        :wait -> :nothing
        {:notify, kind} -> notify(expiry, kind, now, deps)
        :delete -> delete(network, deps)
      end
    end
  end

  defp notify(expiry, kind, now, deps) do
    network = deps.repository.search(NetworkId.new!(expiry.network_id))

    sent =
      deps.expiry_notifier.notify(%{
        network: expiry.network_id,
        name: network.name,
        user_ids: for(m <- deps.memberships.list(expiry.network_id), m.admin, do: m.user_id),
        ends_at: Expiry.ends_at(expiry, now),
        kind: kind
      })

    now = deps.clock.utc_now()

    case sent do
      :ok -> note(expiry, &Expiry.notified(&1, kind, now), :notified, deps)
      :error -> note(expiry, &Expiry.not_notified(&1, now), :waiting, deps)
    end
  end

  # only for the date that was told: another one needs its own notices
  defp note(told, change, result, deps) do
    deps.transaction.run(fn ->
      _ = deps.repository.lock(NetworkId.new!(told.network_id))
      current = deps.expiries.get(told.network_id)

      if current && {current.expires_at, current.set_at} == {told.expires_at, told.set_at},
        do: :ok = deps.expiries.save(change.(current))

      {:ok, result}
    end)
    |> elem(1)
  end

  defp delete(network, deps) do
    {:ok, result} =
      deps.transaction.run(fn ->
        stored = deps.repository.lock(NetworkId.new!(network))
        expiry = deps.expiries.get(network)
        due? = expiry && ends?(stored) && Expiry.step(expiry, deps.clock.utc_now()) == :delete
        if due?, do: remove(stored, deps), else: {:ok, :nothing}
      end)

    result
  end

  defp remove(network, deps) do
    with {:ok, _} <- Removal.run(deps, network, &Network.expire/1), do: {:ok, :deleted}
  end

  defp ends?(%{origin: :open, status: status}), do: status != :deleted
  defp ends?(_network), do: false

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
