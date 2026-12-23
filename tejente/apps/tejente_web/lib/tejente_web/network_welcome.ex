defmodule TejenteWeb.NetworkWelcome do
  @moduledoc """
  The onboarding of a network (ON19–ON27), at the web edge: whether its administrator still goes to it, and
  where it ends. `networks` keeps the date and says who may read and write it.
  """
  use TejenteWeb, :verified_routes

  alias Tejente.Networks.Settings.Application.{EndNetworkOnboarding, GetNetworkOnboarding}

  @doc "Whether the screen of a network must give way to its onboarding, from the assigns of `NetScope`."
  @spec pending?(map()) :: boolean()
  def pending?(%{admin: false}), do: false

  def pending?(%{current_actor: actor, network: network}),
    do: GetNetworkOnboarding.run(%{actor: actor, network: network}) == {:ok, %{pending: true}}

  @doc """
  Ends the onboarding and answers where to go next. The one place where it ends: who may not end it (no
  longer an administrator, a suspended network) just goes back to the network.
  """
  @spec finish(Tejente.Shared.Actor.t(), String.t()) :: String.t()
  def finish(actor, network) do
    case EndNetworkOnboarding.run(%{actor: actor, network: network}) do
      :ok -> ~p"/n/#{network}/connect"
      {:error, _} -> ~p"/n/#{network}"
    end
  end
end
