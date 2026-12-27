defmodule Tejente.Networks.Settings.Application.RequireNetworkAiKey do
  @moduledoc """
  AIK6: the instance admin demands, or stops demanding, that a network pays its AI with an OpenRouter key of its
  own. While it is demanded and there is none, the network is not fully set up and its AI does not work. The change
  is told in the admin log of the network; the same again changes nothing. `input`: `actor`, `id`, `required`.
  The demand of a network born from open registration cannot be changed: `{:error, {:open_network, id}}` (AIK7).
  """
  use Tejente.Shared.UseCase

  alias Tejente.Networks.Memberships.Application.Invitations
  alias Tejente.Networks.Networks.Application.{Lifecycle, Permissions}
  alias Tejente.Networks.Networks.Domain.NetworkId

  @permission Permissions.fetch!("networks.network.require_ai_key")

  @impl true
  def run(%{required: required} = input, deps \\ deps()) when is_boolean(required) do
    Lifecycle.with_network(input, deps, @permission, &demand(&1.id.value, required, deps))
  end

  defp demand(id, required, deps) do
    with {:ok, _} <- deps.transaction.run(fn -> change(id, required, deps) end), do: :ok
  end

  # two at once: the second waits for the row and finds it done
  defp change(id, required, deps) do
    network = deps.repository.lock(NetworkId.new!(id))

    with :ok <- Invitations.not_deleted(network),
         :ok <- demandable(network) do
      if network.own_ai_key_required != required, do: record(network.id, required, deps)
      {:ok, :done}
    end
  end

  defp demandable(%{origin: :open, id: id}), do: {:error, {:open_network, id.value}}
  defp demandable(_network), do: :ok

  defp record(id, required, deps) do
    :ok = deps.repository.require_ai_key(id, required)

    :ok =
      Invitations.log(deps, id.value, %{
        event: "settings.changed",
        by: "instance-admin",
        detail: %{"ai_key" => if(required, do: "required", else: "optional")}
      })
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
