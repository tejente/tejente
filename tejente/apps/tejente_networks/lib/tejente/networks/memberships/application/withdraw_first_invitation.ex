defmodule Tejente.Networks.Memberships.Application.WithdrawFirstInvitation do
  @moduledoc """
  ON16, AUTH22: the instance account takes back an open administrator invitation it made itself, while the
  network has no administrator, to make another. Anything else is `:not_withdrawable`: the invitations of a
  network are revoked by its admins (`RevokeInvitation`).

  `input`: `actor` (`networks.membership.invite_first_admin`), `network`, `id`.
  """
  alias Tejente.Networks.Memberships.Application.{Invitations, Permissions}
  alias Tejente.Networks.Memberships.Domain.Invitation
  alias Tejente.Shared.Authorization

  @permission Permissions.fetch!("networks.membership.invite_first_admin")

  @spec run(map(), map()) :: :ok | {:error, term()}
  def run(input, deps \\ deps()) do
    with :ok <- Authorization.authorize(input[:actor], @permission),
         do: deps.transaction.run(fn -> withdraw(deps, input) end)
  end

  defp withdraw(deps, %{network: network, id: id}) do
    by = Invitations.instance_admin()
    :ok = Invitations.lock_first_admin(deps, network)

    # the row is locked, so an acceptance under way ends first and is seen; the invitation before the
    # memberships, as in `CreateInvitation`
    with %Invitation{token_hash: hash} <- deps.invitations.get(network, id),
         %Invitation{admin: true, created_by: ^by} = i <- deps.invitations.get_locked(hash),
         true <- Invitation.open?(i, Invitations.now(deps)),
         false <- Invitations.has_admin?(deps, network),
         :ok <- deps.invitations.update(%{i | status: :revoked}) do
      Invitations.log_invitation(deps, "invitation.revoked", i, by)
    else
      {:error, _} = error -> error
      _ -> {:error, :not_withdrawable}
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
