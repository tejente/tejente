defmodule TejenteWeb.Setup do
  @moduledoc """
  ON3, ON4: who goes through the onboarding of the instance, and where an account lands. The onboarding is for
  who may create networks while the installation has never had one; deleted networks count, since they stay
  listed.
  """
  use TejenteWeb, :verified_routes

  alias Tejente.Networks.Memberships.Application.ListMyNetworks
  alias Tejente.Networks.Networks.Application.ListNetworks
  alias Tejente.Shared.{Actor, Authorization}

  @create "networks.network.create"

  @spec may_create?(Actor.t()) :: boolean()
  def may_create?(actor), do: Authorization.allowed?(actor, @create)

  @doc "Whether `/setup` applies to `actor` now."
  @spec pending?(Actor.t()) :: boolean()
  def pending?(actor), do: may_create?(actor) and never_had_a_network?()

  # the instance's own question, whatever else the account may read
  defp never_had_a_network?, do: match?({:ok, []}, ListNetworks.run(%{actor: Actor.system()}))

  @doc "The first screen of a signed-in account."
  @spec landing(Actor.t()) :: String.t()
  def landing(actor) do
    cond do
      pending?(actor) -> ~p"/setup"
      may_create?(actor) and no_networks?(actor) -> ~p"/admin/networks"
      true -> ~p"/networks"
    end
  end

  defp no_networks?(actor),
    do: match?({:ok, []}, ListMyNetworks.run(Actor.principal_id(actor)))
end
