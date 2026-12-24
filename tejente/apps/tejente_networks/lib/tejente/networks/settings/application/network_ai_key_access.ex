defmodule Tejente.Networks.Settings.Application.NetworkAiKeyAccess do
  @moduledoc false
  # Shared by the use cases of the OpenRouter key of a network (AIK1).
  alias Tejente.Networks.Memberships.Application.Invitations
  alias Tejente.Networks.Networks.Domain.Network
  alias Tejente.Networks.Settings.Application.NetworkMailAccess

  # the same people as the mail: an administrator by membership, signed in; no agent key, no instance account
  defdelegate admin(input, deps), to: NetworkMailAccess

  def writable(network) do
    if Network.writable?(network),
      do: :ok,
      else: {:error, {:network_suspended, network.id.value}}
  end

  @doc "One entry of the admin log: who, with nothing of the key."
  def log(deps, network, caller, what) do
    Invitations.log(deps, network, %{
      event: "settings.changed",
      by: caller.actor_id,
      detail: %{"ai_key" => what}
    })
  end
end
