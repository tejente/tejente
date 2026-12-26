defmodule Tejente.Networks.Networks.Application.CreateNetwork do
  @moduledoc """
  TN6: the instance admin creates a network with its settings (areas and
  policies as in `network.json`, LLM settings, vault prefix, quotas). Ids are
  slugs; an existing id is refused. With `first: true` (the onboarding, ON11) it is also refused,
  `:not_first_network`, once there is any network: asked holding the lock, so two at once make one.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Networks.Networks.Application.{NewNetwork, Permissions, SetupState}
  alias Tejente.Networks.Networks.Domain.Network
  alias Tejente.Networks.Settings.Domain.Settings
  alias Tejente.Shared.Authorization

  @permission Permissions.fetch!("networks.network.create")

  @impl true
  def run(input, deps \\ deps()) do
    with :ok <- Authorization.authorize(input[:actor], @permission),
         {:ok, id, name} <- NewNetwork.parse(input, deps) do
      {network, events} = Network.create(id, name)
      settings = Settings.new(id.value, Map.get(input, :settings, %{}))
      first? = input[:first] == true
      deps.transaction.run(fn -> save(deps, network, events, settings, first?) end)
    end
  end

  defp save(deps, network, events, settings, first?) do
    with :ok <- first(deps, first?),
         :ok <- NewNetwork.save(deps, network, events, settings),
         do: {:ok, Network.summary(network)}
  end

  defp first(_deps, false), do: :ok

  defp first(deps, true) do
    :ok = SetupState.lock(deps)
    if SetupState.read(deps) == :no_network, do: :ok, else: {:error, :not_first_network}
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
