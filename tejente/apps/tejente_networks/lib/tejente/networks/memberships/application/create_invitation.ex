defmodule Tejente.Networks.Memberships.Application.CreateInvitation do
  @moduledoc """
  IV1: a network admin invites a person by e-mail. Returns the token **once**; only its hash is stored.
  The actor name must be free (not a member, not reserved by a member who left, not promised to another
  open invitation). The caller sends the e-mail after this commits (ML2).

  Accounts are created only by accepting an invitation (AUTH11), so whoever holds
  `networks.membership.invite_first_admin` without being an admin of the network (the instance account,
  AUTH22) may invite one thing: its first administrator, a person with `admin` and `role:admin`. Anything else
  is refused, `{:forbidden, :network_admin}`; and `:first_admin_not_needed` when the network already has an
  administrator or an open administrator invitation. It is asked inside the transaction, holding the lock of
  the network. Such an invitation is recorded as created by `instance-admin`.

  In a network born from open registration it is refused, `{:invitation_limit, n}`, past the invitations of a
  day (OR6).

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
    with {:ok, network, who} <- Invitations.inviter(input, deps),
         net = network.id.value,
         created_by = recorded(who),
         :ok <- allowed_fields(who, input),
         :ok <- Invitations.valid_member_fields(deps, net, input),
         :ok <- Invitations.not_waiting(deps, net, input[:email], input[:actor_id]),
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
         :ok <- deps.transaction.run(fn -> save(deps, network, invitation, who, input) end) do
      {:ok, %{invitation: invitation, token: token}}
    end
  end

  defp recorded(:instance), do: Invitations.instance_admin()
  defp recorded(actor_id), do: actor_id

  defp save(deps, network, invitation, who, input) do
    with :ok <- Invitations.daily_limit(deps, network),
         :ok <- only_admin(deps, invitation.network_id, who),
         :ok <- first_admin(deps, invitation.network_id, input),
         :ok <- deps.invitations.save(invitation),
         do:
           Invitations.log_invitation(deps, "invitation.sent", invitation, invitation.created_by)
  end

  defp allowed_fields(:instance, input) do
    if Invitations.first_admin?(input), do: :ok, else: {:error, {:forbidden, :network_admin}}
  end

  defp allowed_fields(_admin, _input), do: :ok

  # AUTH22: the invitations are read before the memberships, so an acceptance that lands in between is seen
  # as one or the other
  defp only_admin(deps, network, :instance) do
    :ok = Invitations.lock_first_admin(deps, network)

    if Invitations.open_admin_invitations(deps, network) == [] and
         not Invitations.has_admin?(deps, network),
       do: :ok,
       else: {:error, :first_admin_not_needed}
  end

  defp only_admin(_deps, _network, _admin), do: :ok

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
