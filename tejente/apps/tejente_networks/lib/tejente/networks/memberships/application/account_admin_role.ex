defmodule Tejente.Networks.Memberships.Application.AccountAdminRole do
  @moduledoc """
  AUTH14, AUTH15: how an actor may create accounts and reset passwords in a network: as its admin
  (`:network_admin`, read from their membership on every call) or as the instance admin (`:instance_admin`,
  who has no membership). The web gives each of them the permissions of `accounts` that fit the case and
  nothing more. `input`: `actor`, `network`.
  """
  alias Tejente.Networks.Memberships.Application.Invitations

  @spec run(map(), map()) :: {:ok, :network_admin | :instance_admin} | {:error, term()}
  def run(input, deps \\ deps()) do
    with {:ok, _network, who} <- Invitations.inviter(input, deps) do
      {:ok, if(who == "instance-admin", do: :instance_admin, else: :network_admin)}
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
