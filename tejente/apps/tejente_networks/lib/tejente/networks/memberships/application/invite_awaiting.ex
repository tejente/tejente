defmodule Tejente.Networks.Memberships.Application.InviteAwaiting do
  @moduledoc """
  NI19 (ADR-159): an administrator invites one who waits since an import, with their own actor id,
  administrator flag and the roles they still have; their name and the end and reason of their roles are given
  when they accept (`AcceptInvitation`). Somebody already invited is `{:ok, :already_invited}`: pressing
  twice, or from two windows, makes one invitation.

  AUTH21 is asked here, with the account of their e-mail (`user_id`, resolved at the edge, or nil), and again
  when accepting: a package can put any address there. It counts for the invitations of a day (OR6). Refused,
  they go on waiting.

  `email` is the address the administrator was looking at, the one whose account the edge resolved: if it was
  corrected meanwhile nobody is invited (`:email_changed`).

  `input`: `actor`, `network`, `actor_id`, `email`, `user_id`. Returns `{:ok, %{invitation, token, dropped}}`, where
  `dropped` are the roles the network no longer gives.
  """
  alias Tejente.Networks.Memberships.Application.{
    Awaiting,
    Eligibility,
    Invitations,
    ListAwaiting
  }

  alias Tejente.Networks.Memberships.Domain.Invitation

  @spec run(map(), map()) :: {:ok, map() | :already_invited} | {:error, term()}
  def run(input, deps \\ deps()) do
    with {:ok, network, caller} <- Invitations.admin_of(input, deps) do
      deps.transaction.run(fn -> invite(deps, network, caller.actor_id, input) end)
    end
  end

  # the account first and then those who wait, as accepting does; both before the row of the network
  defp invite(deps, network, by, input) do
    net = network.id.value
    if user_id = input[:user_id], do: :ok = deps.account_lock.lock(user_id)
    :ok = Awaiting.lock(deps, net)

    with {:ok, member} <- Awaiting.find(deps, net, input[:actor_id]),
         :ok <- has_email(member),
         :ok <- seen(member, input[:email]) do
      if invited?(deps, net, member),
        do: {:ok, :already_invited},
        else: send_one(deps, network, by, member, input[:user_id])
    end
  end

  defp seen(member, email),
    do: if(Awaiting.same_email?(member.email, email), do: :ok, else: {:error, :email_changed})

  defp invited?(deps, net, member) do
    deps
    |> Awaiting.pending(net, member.actor_id)
    |> Enum.any?(&(Awaiting.open?(deps, &1) and Awaiting.same_email?(member.email, &1.email)))
  end

  defp send_one(deps, network, by, member, user_id) do
    net = network.id.value
    now = Invitations.now(deps)
    given = MapSet.new(for r <- deps.roles.list(net), r.state != :archived, do: r.id)
    %{roles: roles, gone: gone} = ListAwaiting.roles(member, given, now)

    with :ok <- eligible(deps, net, user_id),
         :ok <- free(deps, net, member.actor_id),
         {:ok, invitation, token} <-
           Invitation.issue(
             %{
               network_id: net,
               email: member.email,
               actor_id: member.actor_id,
               kind: member.kind,
               roles: roles,
               admin: member.admin,
               created_by: by
             },
             now
           ),
         :ok <- Invitations.daily_limit(deps, network),
         :ok <- deps.invitations.save(invitation),
         :ok <- Invitations.log_invitation(deps, "invitation.sent", invitation, by) do
      {:ok, %{invitation: invitation, token: token, dropped: gone}}
    end
  end

  defp has_email(%{email: email}) when is_binary(email) and email != "", do: :ok
  defp has_email(_member), do: {:error, :no_email}

  defp eligible(_deps, _net, nil), do: :ok

  defp eligible(deps, net, user_id) do
    with :ok <- Eligibility.check(deps, user_id) do
      if deps.memberships.search(user_id, net),
        do: {:error, {:already_member, net}},
        else: :ok
    end
  end

  # a member who came after the import may have taken their id
  defp free(deps, net, actor_id),
    do: Invitations.actor_free?(deps, net, actor_id, nil, actor_id)

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
