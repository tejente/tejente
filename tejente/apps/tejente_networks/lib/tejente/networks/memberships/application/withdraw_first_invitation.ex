defmodule Tejente.Networks.Memberships.Application.WithdrawFirstInvitation do
  @moduledoc """
  ON16: the instance admin takes back an invitation it made itself while the network has no member, when the
  account of the first administrator could not be created from it. Anything else is `:not_withdrawable`: the
  invitations of a network are revoked by its admins (`RevokeInvitation`).

  `input`: `actor` (`networks.membership.add`), `network`, `id`.
  """
  alias Tejente.Networks.Memberships.Application.{Invitations, Permissions}
  alias Tejente.Networks.Memberships.Domain.Invitation
  alias Tejente.Shared.Authorization

  @permission Permissions.fetch!("networks.membership.add")

  @spec run(map(), map()) :: :ok | {:error, term()}
  def run(input, deps \\ deps()) do
    with :ok <- Authorization.authorize(input[:actor], @permission),
         do: deps.transaction.run(fn -> withdraw(deps, input) end)
  end

  defp withdraw(deps, %{network: network, id: id}) do
    by = Invitations.instance_admin()

    with %Invitation{status: :pending, created_by: ^by} = i <- deps.invitations.get(network, id),
         [] <- deps.memberships.list(network),
         :ok <- deps.invitations.update(%{i | status: :revoked}) do
      Invitations.log_invitation(deps, "invitation.revoked", i, by)
    else
      {:error, _} = error -> error
      _ -> {:error, :not_withdrawable}
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
