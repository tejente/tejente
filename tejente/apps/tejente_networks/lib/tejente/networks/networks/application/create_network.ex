defmodule Tejente.Networks.Networks.Application.CreateNetwork do
  @moduledoc """
  TN6: the instance admin creates a network with its settings (areas and
  policies as in `network.json`, LLM settings, vault prefix, quotas). Ids are
  slugs; an existing id is refused, and so is an area id too long for a new area (`AreaTree`, AR1).
  With `first_area`, a description, a network whose settings name no area is
  born with one (ON41). With `first: true` (the onboarding, ON11) it is also refused,
  `:not_first_network`, once there is any network: asked holding the lock, so two at once make one.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Networks.Networks.Application.{NewNetwork, Permissions, SetupState}
  alias Tejente.Networks.Networks.Domain.Network
  alias Tejente.Networks.Settings.Domain.{AreaTree, Settings}
  alias Tejente.Shared.Authorization

  @permission Permissions.fetch!("networks.network.create")

  @impl true
  def run(input, deps \\ deps()) do
    with :ok <- Authorization.authorize(input[:actor], @permission),
         {:ok, id, name} <- NewNetwork.parse(input, deps),
         settings = settings(id, input),
         :ok <- AreaTree.new_ids(settings.areas) do
      {network, events} = Network.create(id, name)
      first? = input[:first] == true
      deps.transaction.run(fn -> save(deps, network, events, settings, first?) end)
    end
  end

  defp settings(id, input) do
    id.value
    |> Settings.new(Map.get(input, :settings, %{}))
    |> Settings.with_first_area(input[:first_area])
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
