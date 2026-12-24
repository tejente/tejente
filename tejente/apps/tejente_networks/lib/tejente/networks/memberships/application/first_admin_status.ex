defmodule Tejente.Networks.Memberships.Application.FirstAdminStatus do
  @moduledoc """
  AUTH22: what whoever names first administrators may know of the people of a network, and nothing more:
  whether it has an administrator, an open administrator invitation (with the address it went to, and whether
  it may be withdrawn: only one the instance made) or neither. `input`: `actor`
  (`networks.membership.invite_first_admin`), `network`.
  """
  alias Tejente.Networks.Memberships.Application.{Invitations, Permissions}
  alias Tejente.Shared.Authorization

  @permission Permissions.fetch!("networks.membership.invite_first_admin")

  @type invited :: %{id: String.t(), email: String.t(), withdrawable: boolean()}

  @spec run(map(), map()) :: {:ok, :none | :has_admin | {:invited, invited()}} | {:error, term()}
  def run(input, deps \\ deps()) do
    with :ok <- Authorization.authorize(input[:actor], @permission),
         do: {:ok, status(deps, input[:network])}
  end

  # the invitations before the memberships: an acceptance in between is seen as one or the other
  defp status(deps, network) do
    open = Invitations.open_admin_invitations(deps, network)

    cond do
      Invitations.has_admin?(deps, network) -> :has_admin
      open == [] -> :none
      true -> {:invited, invited(open)}
    end
  end

  # the one it may withdraw first
  defp invited(open) do
    by = Invitations.instance_admin()
    i = Enum.find(open, hd(open), &(&1.created_by == by))
    %{id: i.id, email: i.email, withdrawable: i.created_by == by}
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
