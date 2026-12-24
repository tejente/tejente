defmodule TejenteWeb.Mcp.Member do
  @moduledoc """
  The `member` tool (SPRINT-040): the people of a network, one action per use case of
  `Tejente.Networks.Memberships`.

  `list` and `get` need `networks.member.read` and answer the directory any member sees (ADR-044). An admin
  of the network whose key also holds `networks.member.manage` gets the administration view instead. Every
  other action needs `networks.member.manage`, and its use case reads the membership `admin` flag.

  `create` and `reset_password` (SPRINT-041, AUTH19, AUTH20) go through `AccountsAdmin`, as the screens do, and
  only for an admin of the network (never the instance permissions of the key's owner). The temporary password
  is in that one answer and nowhere else.
  """
  alias Tejente.Networks.Memberships.Application.{
    CreateInvitation,
    FindMemberUser,
    ListDirectory,
    ListInvitations,
    ListMembers,
    ListRoleAssignments,
    ResendInvitation,
    RevokeInvitation,
    UpdateMember
  }

  alias Tejente.Networks.Memberships.Application.Permissions
  alias Tejente.Networks.Networks.Application.LoadNetworkConfig
  alias Tejente.Networks.Roles.Application.ListRoles
  alias Tejente.Networks.Settings.Application.SharingSettings
  alias Tejente.Shared.Actor
  alias TejenteWeb.AccountsAdmin
  alias TejenteWeb.AgentsAdmin
  alias TejenteWeb.Directory
  alias TejenteWeb.Mail
  alias TejenteWeb.Mcp.ToolKit
  alias TejenteWeb.RolesAdmin

  @read Permissions.fetch!("networks.member.read")
  @manage Permissions.fetch!("networks.member.manage")

  @manage_actions ~w(invite create update reset_password remove resend_invitation revoke_invitation settings)

  def call(args, session) do
    # a missing or unknown action is left to the schema check, which only needs the lesser permission
    permission = if args["action"] in @manage_actions, do: @manage, else: @read

    ToolKit.admin_call(
      session,
      args,
      permission,
      fn actor, network, cmd -> act(cmd[:action], session, actor, network, cmd) end,
      tool: :member
    )
  end

  # --- reading ------------------------------------------------------------------

  defp act(action, session, actor, network, cmd) when action in [:list, :get] do
    case records(session, actor, network) do
      {:admin, records} -> admin_view(action, actor, network, cmd, records)
      :directory -> directory_view(action, actor, network, cmd)
      {:error, _} = error -> error
    end
  end

  # --- writing ------------------------------------------------------------------

  # Reading the flags is allowed on a suspended network; changing them is not.
  defp act(:settings, session, actor, network, cmd) do
    input =
      Map.merge(
        %{actor: actor, network: network},
        Map.take(cmd, [:show_member_emails, :email_document_notices])
      )

    if map_size(input) == 2,
      do: SharingSettings.run(input),
      else: active(session, fn -> SharingSettings.run(input) end)
  end

  defp act(action, session, actor, network, cmd) do
    if Atom.to_string(action) in @manage_actions,
      do: active(session, fn -> write(action, actor, network, cmd) end),
      else: {:error, {:invalid, __MODULE__, :action}}
  end

  # Whether the caller gets the administration view: its key may manage members and the person behind it is
  # an admin of the network (`ListMembers` reads the flag).
  defp records(session, actor, network) do
    if ToolKit.allowed?(session, @manage) do
      case ListMembers.run(%{actor: actor, network: network}) do
        {:ok, records} -> {:admin, records}
        {:error, {:forbidden, :network_admin}} -> :directory
        error -> error
      end
    else
      :directory
    end
  end

  defp directory_view(:list, actor, network, _cmd), do: Directory.public(actor, network)

  defp directory_view(:get, actor, network, cmd) do
    with {:ok, actor_id} <- required(cmd, :actor_id),
         {:ok, %{members: members}} <- Directory.public(actor, network),
         {:ok, member} <- find(members, actor_id),
         do: {:ok, %{member: member}}
  end

  defp admin_view(:list, actor, network, _cmd, records) do
    with {:ok, directory} <- ListDirectory.run(%{actor: actor, network: network}),
         {:ok, invitations} <- ListInvitations.run(%{actor: actor, network: network}),
         {:ok, catalog} <- ListRoles.run(%{actor: RolesAdmin.acting(actor), network: network}),
         {:ok, history} <- ListRoleAssignments.run(%{actor: actor, network: network}) do
      members =
        for member <- Directory.admin(directory.members, records, network),
            do: Map.delete(member, :role_until)

      # what can be given, without the fields of the role cards
      catalog =
        for role <- catalog,
            role.state == :active,
            do: Map.drop(role, [:state, :template, :areas])

      {:ok,
       %{
         members: members,
         invitations: invitations,
         settings: Map.take(directory, [:show_member_emails, :email_document_notices]),
         catalog: catalog,
         history: history
       }}
    end
  end

  defp admin_view(:get, actor, network, cmd, records) do
    with {:ok, actor_id} <- required(cmd, :actor_id),
         {:ok, members} <- Directory.members(actor, network),
         {:ok, found} <- find(members, actor_id),
         {:ok, member} <- find(Directory.admin([found], records, network), actor_id) do
      {until, member} = Map.pop(member, :role_until)
      expiry = for role <- member.roles, do: %{role: role, until: until[role]}

      with {:ok, agents} <- AgentsAdmin.list(actor, network) do
        count = Enum.count(agents, &(&1.actor_id == actor_id))
        {:ok, %{member: Map.merge(member, %{role_expiry: expiry, agent_count: count})}}
      end
    end
  end

  defp find(members, actor_id) do
    case Enum.find(members, &(&1.actor_id == actor_id)) do
      nil -> {:error, {:not_found, :member, actor_id}}
      member -> {:ok, member}
    end
  end

  defp write(:invite, actor, network, cmd) do
    with {:ok, email} <- required(cmd, :email),
         {:ok, actor_id} <- required(cmd, :actor_id) do
      input = %{
        actor: actor,
        network: network,
        email: email,
        actor_id: actor_id,
        kind: cmd[:kind] || :person,
        roles: cmd[:roles] || [],
        admin: cmd[:admin] == true
      }

      with {:ok, result} <- CreateInvitation.run(input), do: sent(result, network)
    end
  end

  # AUTH19: an account without mail. `requestId` is required, and repeating the call never shows the password
  # again: it was never stored.
  defp write(:create, actor, network, cmd) do
    with {:ok, email} <- required(cmd, :email),
         {:ok, actor_id} <- required(cmd, :actor_id),
         {:ok, _request_id} <- required(cmd, :request_id),
         :ok <- administers(actor, network) do
      fields = %{
        email: email,
        actor_id: actor_id,
        kind: cmd[:kind] || :person,
        roles: cmd[:roles] || [],
        admin: cmd[:admin] == true
      }

      case AccountsAdmin.create(actor, network, fields) do
        {:ok, account} -> {:ok, account_answer(actor_id, account)}
        {:error, error} -> {:error, create_error(error, actor, network, fields)}
      end
    end
  end

  # AUTH20; nobody resets their own account through an agent: it would close their sessions and hand the
  # agent the way in
  defp write(:reset_password, actor, network, cmd) do
    with {:ok, actor_id} <- required(cmd, :actor_id),
         :ok <- confirmed(cmd, :actor_id),
         :ok <- administers(actor, network),
         :ok <- not_own_account(actor, network, actor_id) do
      case AccountsAdmin.reset(actor, network, actor_id, cmd[:revoke_agents] == true) do
        {:ok, reset} -> {:ok, Map.put(reset, :actor_id, actor_id)}
        {:error, {:not_found, _, _}} -> {:error, {:not_found, :member, actor_id}}
        error -> error
      end
    end
  end

  defp write(:update, actor, network, cmd) do
    with {:ok, actor_id} <- required(cmd, :actor_id) do
      input =
        Map.merge(
          %{actor: actor, network: network, actor_id: actor_id},
          Map.take(cmd, [:kind, :roles, :admin, :name, :reason])
        )

      UpdateMember.run(input)
    end
  end

  # the actor id typed again, the same guard the screens ask for
  defp write(:remove, actor, network, cmd) do
    with {:ok, actor_id} <- required(cmd, :actor_id),
         :ok <- confirmed(cmd, :actor_id),
         :ok <- AgentsAdmin.remove_member(actor, network, actor_id, cmd[:reason]) do
      {:ok, %{actorId: actor_id, removed: true}}
    end
  end

  defp write(:revoke_invitation, actor, network, cmd) do
    with {:ok, id} <- required(cmd, :invitation_id),
         :ok <- RevokeInvitation.run(%{actor: actor, network: network, id: id}) do
      {:ok, %{invitationId: id, status: :revoked}}
    end
  end

  defp write(:resend_invitation, actor, network, cmd) do
    with {:ok, id} <- required(cmd, :invitation_id),
         {:ok, result} <- ResendInvitation.run(%{actor: actor, network: network, id: id}),
         do: sent(result, network)
  end

  # The membership flag, read on this call (MAN2), before the call says anything about the account.
  defp administers(actor, network) do
    with {:ok, _} <- ListMembers.run(%{actor: actor, network: network}), do: :ok
  end

  # the account of the person behind the key; an unknown member is left to the reset to answer
  defp not_own_account(actor, network, actor_id) do
    case FindMemberUser.run(%{actor: actor, network: network, actor_id: actor_id}) do
      {:ok, user_id} ->
        if user_id == Actor.principal_id(actor), do: {:error, :own_account}, else: :ok

      {:error, _} ->
        :ok
    end
  end

  # Never the user id; a person who already had an account gets no password.
  defp account_answer(actor_id, %{outcome: :joined}), do: %{actor_id: actor_id, outcome: :joined}

  defp account_answer(actor_id, account) do
    account
    |> Map.take([:outcome, :temporary_password, :valid_until])
    |> Map.put(:actor_id, actor_id)
  end

  # The same name with the same e-mail is a repeated create: say how to get a new password.
  defp create_error(:actor_taken, actor, network, fields) do
    with {:ok, members} <- Directory.members(actor, network),
         {:ok, member} <- find(members, fields.actor_id),
         email when is_binary(email) <- Directory.emails([member])[member.user_id],
         true <- email == fields.email |> String.trim() |> String.downcase() do
      {:already_created, fields.actor_id}
    else
      _ -> :actor_taken
    end
  end

  # the errors of an account or a membership may carry ids of people: none of them leaves
  defp create_error({:already_exists, _, _}, _actor, _network, _fields), do: :already_member
  defp create_error({:email_taken, _}, _actor, _network, _fields), do: :email_taken

  defp create_error({:invalid, Tejente.Accounts.Users.Domain.Email, _}, _actor, _network, _f),
    do: {:invalid, __MODULE__, :email}

  defp create_error(error, _actor, _network, _fields), do: error

  # The link travels once; never the stored token hash.
  defp sent(%{invitation: invitation, token: token}, network) do
    link = invitation_link(token)

    {:ok,
     %{
       invitation:
         Map.take(invitation, [
           :id,
           :email,
           :actor_id,
           :kind,
           :roles,
           :admin,
           :expires_at,
           :status
         ]),
       link: link,
       mail: deliver_invitation(invitation, link, network)
     }}
  end

  defp deliver_invitation(invitation, link, network) do
    name =
      case LoadNetworkConfig.run(network) do
        {:ok, %{name: name}} -> name
        _ -> network
      end

    message =
      Mail.InvitationMail.build(%{
        email: invitation.email,
        network_name: name,
        actor_id: invitation.actor_id,
        link: link,
        expires_at: invitation.expires_at,
        locale: Mail.recipient_locale(invitation.email)
      })

    case Mail.deliver_for(network, message) do
      :ok -> :sent
      {:error, :mail_unavailable} -> :unavailable
      {:error, _} -> :failed
    end
  end

  # Same absolute link the members screen shows once (ML2).
  defp invitation_link(token) do
    base =
      if Mail.public_url() == "",
        do: TejenteWeb.Endpoint.url(),
        else: Mail.public_url()

    base <> "/invitations/" <> token
  end

  defp active(%{assigns: %{network_status: :active}}, fun), do: fun.()

  defp active(session, _fun),
    do: {:error, {:network_suspended, session.assigns.network}}

  defp required(cmd, key) do
    case cmd[key] do
      value when is_binary(value) and value != "" -> {:ok, value}
      _ -> {:error, {:invalid, __MODULE__, key}}
    end
  end

  defp confirmed(cmd, key) do
    if cmd[:confirm] == cmd[key],
      do: :ok,
      else: {:error, {:confirmation_required, cmd[key]}}
  end
end
