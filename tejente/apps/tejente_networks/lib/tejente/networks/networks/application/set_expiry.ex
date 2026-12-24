defmodule Tejente.Networks.Networks.Application.SetExpiry do
  @moduledoc """
  OR12: the instance account changes the date on which a network of open origin ends, or removes it. `input`: `actor`,
  `id` and `expires_at`, a `DateTime` to come or nil for never. The notices start again with the new date, and the
  admin log of the network tells it. A network made by the instance never ends: `{:error, :not_from_registration}`.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Networks.AdminLog.Domain, as: AdminLog
  alias Tejente.Networks.Networks.Application.{Lifecycle, Permissions}
  alias Tejente.Networks.Networks.Domain.Expiry

  @permission Permissions.fetch!("networks.registration.manage")

  @impl true
  def run(input, deps \\ deps()) do
    Lifecycle.with_network(input, deps, @permission, fn network ->
      deps.transaction.run(fn -> change(network.id, input[:expires_at], deps) end)
    end)
  end

  # the row of the network is what the deletion locks too: one of the two sees what the other did
  defp change(id, date, deps) do
    now = deps.clock.utc_now()

    with :ok <- may_end(deps.repository.lock(id)),
         {:ok, expiry} <- expiry(id.value, date, now),
         :ok <- save(id.value, expiry, deps),
         :ok <- log(id.value, expiry, now, deps),
         do: {:ok, expiry && expiry.expires_at}
  end

  defp may_end(%{status: :deleted, id: id}), do: {:error, {:network_deleted, id.value}}
  defp may_end(%{origin: :open}), do: :ok
  defp may_end(_network), do: {:error, :not_from_registration}

  defp expiry(_network, nil, _now), do: {:ok, nil}
  defp expiry(network, date, now), do: Expiry.on(network, date, now)

  defp save(network, nil, deps), do: deps.expiries.delete(network)
  defp save(_network, expiry, deps), do: deps.expiries.save(expiry)

  defp log(network, expiry, now, deps) do
    AdminLog.record(deps, network, %{
      at: now,
      event: "settings.changed",
      by: "instance-admin",
      detail: %{
        "expires_at" => if(expiry, do: DateTime.to_iso8601(expiry.expires_at), else: "never")
      }
    })
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
