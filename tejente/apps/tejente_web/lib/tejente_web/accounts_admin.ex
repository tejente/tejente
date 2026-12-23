defmodule TejenteWeb.AccountsAdmin do
  @moduledoc """
  AUTH14, AUTH15: what an admin does about the accounts of a network, composed where the contexts meet.
  `networks` says who may and whether a name is free, `accounts` makes the temporary password and
  resets; neither calls the other, and the web never makes or sees a password beyond handing it, once,
  to the screen that shows it.

  A network admin acts with a small actor built here, after `networks` has confirmed (from their
  membership, on this call) that they administer that network: only the permissions of `accounts` the case
  needs. The instance admin acts with their own.

  Creating is ordered so that it cannot leave a half-made person: the name is checked **before** the
  account exists, then the account, then the membership; the only thing a failure in the last step can
  leave is an account with no network, which the same e-mail completes (it only joins).

  A platform account is refused (AUTH21), before anything is revoked.

  An account that joins keeps nothing it still had for that network: its keys and connections there are
  revoked before the membership exists, so that orphans never revive (MB9).
  """
  alias Tejente.Accounts.ApiKeys.Application.RevokeUserApiKeys
  alias Tejente.Accounts.OAuth.RevokeUserConnections

  alias Tejente.Accounts.Users.Application.{
    CreateTemporaryUser,
    FindUserIdByEmail,
    ResetPassword
  }

  alias TejenteWeb.{AgentsAdmin, PlatformAccounts, Uuid}

  alias Tejente.Networks.Memberships.Application.{
    AccountAdminRole,
    AddMember,
    CheckMemberSlot,
    FindMemberUser,
    ListMyNetworks
  }

  alias Tejente.Shared.Actor

  @network_admin_permissions ~w(
    accounts.user.create_temporary accounts.user.reset_password accounts.user.find
    networks.membership.add
  )

  @doc """
  Creates the account (or, when the e-mail has one, only the place in the network) and the membership.
  `fields`: `email`, `actor_id`, `kind`, `roles`, `admin`.

  Returns `{:ok, %{outcome: :created | :joined, user_id, temporary_password, valid_until}}`; the password
  is nil when the person already had an account, whose password is not touched.
  """
  @spec create(Actor.t(), String.t(), map()) :: {:ok, map()} | {:error, term()}
  def create(%Actor{} = actor, network, fields) do
    with {:ok, role} <- AccountAdminRole.run(%{actor: actor, network: network}),
         acting = acting(actor, role),
         :ok <- CheckMemberSlot.run(Map.merge(fields, %{actor: actor, network: network})),
         {:ok, found} <- existing(acting, fields.email),
         {:ok, account} <- account(acting, found, fields.email),
         :ok <- eligible(network, found),
         :ok <- revoke_orphans(actor, network, found, fields.actor_id),
         :ok <- add_member(acting, network, account.user_id, fields) do
      {:ok, Map.put(account, :outcome, if(found, do: :joined, else: :created))}
    end
  end

  @doc """
  Resets the password of the member `actor_id` of `network` to a new temporary one, closing their sessions;
  with `revoke_agents`, also their keys and OAuth connections.

  Returns `{:ok, %{temporary_password, valid_until, agents_revoked}}`. A network admin is refused,
  `{:error, {:forbidden, :user_in_other_networks}}`, for a person who belongs to another network.
  """
  @spec reset(Actor.t(), String.t(), String.t(), boolean()) :: {:ok, map()} | {:error, term()}
  def reset(%Actor{} = actor, network, actor_id, revoke_agents) do
    with {:ok, role} <- AccountAdminRole.run(%{actor: actor, network: network}),
         acting = acting(actor, role),
         {:ok, user_id} <-
           FindMemberUser.run(%{actor: actor, network: network, actor_id: actor_id}),
         {:ok, networks} <- ListMyNetworks.run(user_id),
         {:ok, reset} <-
           ResetPassword.run(%{
             actor: acting,
             user_id: user_id,
             network: network,
             networks: Enum.map(networks, & &1.id),
             revoke_agents: revoke_agents == true,
             # `on` by name: an instance admin without a membership cannot read the members
             log: %{names: AgentsAdmin.names(actor, network), on: actor_id}
           }),
         :ok <- revoke(acting, user_id, revoke_agents == true) do
      {:ok, Map.put(reset, :agents_revoked, revoke_agents == true)}
    end
  end

  @doc """
  What the reset screen needs before it offers anything: who the person is and whether this admin may reset
  them. `{:ok, %{actor_id, other_networks, can_reset}}`; the instance admin always can, a network admin only
  when the person belongs to no other network (the use case checks it again).
  """
  @spec preview(Actor.t(), String.t(), String.t()) :: {:ok, map()} | {:error, term()}
  def preview(%Actor{} = actor, network, actor_id) do
    with {:ok, role} <- AccountAdminRole.run(%{actor: actor, network: network}),
         {:ok, user_id} <-
           FindMemberUser.run(%{actor: actor, network: network, actor_id: actor_id}),
         {:ok, networks} <- ListMyNetworks.run(user_id) do
      others = Enum.count(networks, &(&1.id != network))

      {:ok,
       %{
         actor_id: actor_id,
         other_networks: others,
         can_reset: role == :instance_admin or others == 0
       }}
    end
  end

  # The instance admin acts with their own permissions; a network admin with only what the case needs, in the
  # name of the person (an API key acts for its owner, who is who the events name).
  defp acting(actor, :instance_admin), do: actor

  defp acting(actor, :network_admin),
    do: Actor.user(Actor.principal_id(actor), @network_admin_permissions)

  defp existing(acting, email) do
    case FindUserIdByEmail.run(%{actor: acting, email: email}) do
      {:ok, user_id} -> {:ok, user_id}
      {:error, {:not_found, _, _}} -> {:ok, nil}
      {:error, _} = error -> error
    end
  end

  defp account(_acting, user_id, _email) when is_binary(user_id),
    do: {:ok, %{user_id: user_id, temporary_password: nil, valid_until: nil}}

  defp account(acting, nil, email) do
    case CreateTemporaryUser.run(%{actor: acting, id: Uuid.generate(), email: email}) do
      {:ok, created} -> {:ok, Map.take(created, [:user_id, :temporary_password, :valid_until])}
      {:error, _} = error -> error
    end
  end

  # AUTH21: refused before anything is revoked; `AddMember` checks again, with the account locked. A
  # current member is answered as before.
  defp eligible(_network, nil), do: :ok

  defp eligible(network, user_id) do
    with {:ok, networks} <- ListMyNetworks.run(user_id) do
      if not Enum.any?(networks, &(&1.id == network)) and PlatformAccounts.platform?(user_id),
        do: {:error, :account_not_eligible},
        else: :ok
    end
  end

  # A new account has none, and a current member keeps theirs (the membership is refused next).
  defp revoke_orphans(_actor, _network, nil, _actor_id), do: :ok

  defp revoke_orphans(actor, network, user_id, actor_id) do
    with {:ok, networks} <- ListMyNetworks.run(user_id) do
      if Enum.any?(networks, &(&1.id == network)),
        do: :ok,
        else: AgentsAdmin.revoke_of(actor, network, user_id, actor_id)
    end
  end

  defp add_member(acting, network, user_id, fields) do
    AddMember.run(%{
      actor: acting,
      network: network,
      user_id: user_id,
      actor_id: fields.actor_id,
      kind: fields.kind,
      roles: fields.roles,
      admin: fields.admin
    })
  end

  defp revoke(_acting, _user_id, false), do: :ok

  defp revoke(acting, user_id, true) do
    with {:ok, _keys} <- RevokeUserApiKeys.run(%{actor: acting, user_id: user_id}),
         {:ok, _connections} <- RevokeUserConnections.run(%{actor: acting, user_id: user_id}),
         do: :ok
  end
end
