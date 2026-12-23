defmodule Tejente.Networks.Memberships.Application.CreateInvitation do
  @moduledoc """
  IV1: a network admin invites a person by e-mail. Returns the token **once**; only its hash is stored.
  The actor name must be free (not a member, not reserved by a member who left, not promised to another
  open invitation). The caller sends the e-mail after this commits (ML2).

  Accounts are created only by accepting an invitation (AUTH11), so the instance admin, who has no
  membership, may also invite (`networks.membership.add`): that is how a new network gets its first
  admin. Such an invitation is recorded as created by `instance-admin`.

  `input`: `actor`, `network`, `email`, `actor_id`, `kind`, `roles`, `admin`. With `first_admin: true` it
  is refused, `:first_admin_not_needed`, unless the network is the one the onboarding waits for (ON16):
  asked holding the lock, so that of two at once only one is made.
  """
  alias Tejente.Networks.Memberships.Application.Invitations
  alias Tejente.Networks.Memberships.Domain.Invitation
  alias Tejente.Networks.Networks.Application.SetupState

  @spec run(map(), map()) ::
          {:ok, %{invitation: Invitation.t(), token: String.t()}} | {:error, term()}
  def run(input, deps \\ deps()) do
    with {:ok, network, created_by} <- Invitations.inviter(input, deps),
         net = network.id.value,
         :ok <- Invitations.valid_member_fields(deps, net, input),
         :ok <- Invitations.actor_free?(deps, net, input[:actor_id]),
         {:ok, invitation, token} <-
           Invitation.issue(
             %{
               network_id: net,
               email: input[:email],
               actor_id: input[:actor_id],
               kind: input[:kind],
               roles: input[:roles],
               admin: input[:admin],
               created_by: created_by
             },
             Invitations.now(deps)
           ),
         :ok <- deps.transaction.run(fn -> save(deps, invitation, created_by, input) end) do
      {:ok, %{invitation: invitation, token: token}}
    end
  end

  defp save(deps, invitation, by, input) do
    with :ok <- first_admin(deps, invitation.network_id, input),
         :ok <- deps.invitations.save(invitation),
         do: Invitations.log_invitation(deps, "invitation.sent", invitation, by)
  end

  defp first_admin(deps, network, %{first_admin: true}) do
    :ok = SetupState.lock(deps)

    case SetupState.read(deps) do
      {:needs_admin, %{id: ^network}} -> :ok
      _ -> {:error, :first_admin_not_needed}
    end
  end

  defp first_admin(_deps, _network, _input), do: :ok

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
