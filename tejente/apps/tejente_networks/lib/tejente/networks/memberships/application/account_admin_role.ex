defmodule Tejente.Networks.Memberships.Application.AccountAdminRole do
  @moduledoc """
  AUTH14, AUTH15: whether an actor may create accounts and reset passwords in a network: only its admin, read
  from their membership on every call (AUTH22: not the instance account). The web gives them the permissions of
  `accounts` that fit the case and nothing more. `input`: `actor`, `network`.
  """
  alias Tejente.Networks.Memberships.Application.Invitations

  @spec run(map(), map()) :: {:ok, :network_admin} | {:error, term()}
  def run(input, deps \\ deps()) do
    with {:ok, _network, _member} <- Invitations.admin_of(input, deps),
         do: {:ok, :network_admin}
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
