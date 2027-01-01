defmodule Tejente.Networks.Memberships.Application.Invitations do
  @moduledoc false
  # Shared steps of the invitation use cases (IV1..IV4).
  alias Tejente.Networks.AdminLog.Domain, as: AdminLog
  alias Tejente.Networks.Memberships.Application.{NetworkAdmin, Permissions}
  alias Tejente.Networks.Memberships.Domain.{Invitation, Membership}
  alias Tejente.Networks.Networks.Application.Lifecycle
  alias Tejente.Networks.Roles.Domain.Catalog
  alias Tejente.Shared.Authorization

  @invite_first_admin Permissions.fetch!("networks.membership.invite_first_admin")
  @admin_role "role:admin"
  @instance_admin "instance-admin"

  @doc "What an invitation made by the instance admin records as its creator."
  def instance_admin, do: @instance_admin

  @doc """
  Who may invite in a network: its admin, as its actor, or whoever may name the first administrator
  (the instance account, AUTH22), which has no membership. `{:ok, network, who}`, where `who` is the admin's
  actor id or the atom `:instance` (a tag no actor id can equal: the log records it as `instance-admin`), or `{:error, {:forbidden, :network_admin}}`.
  """
  def inviter(input, deps) do
    case admin_of(input, deps) do
      {:ok, network, caller} ->
        {:ok, network, caller.actor_id}

      {:error, {:forbidden, :network_admin}} = denied ->
        if may_name_first_admin?(input[:actor]),
          do: instance_network(input, deps),
          else: denied

      error ->
        error
    end
  end

  def may_name_first_admin?(actor), do: Authorization.allowed?(actor, @invite_first_admin)

  @doc "Whether `fields` are those of a first administrator: a person, `admin`, with `role:admin` alone."
  def first_admin?(%{kind: :person, admin: true, roles: [@admin_role]}), do: true
  def first_admin?(_fields), do: false

  defp instance_network(input, deps) do
    with {:ok, id} <- Lifecycle.parse_id(input[:network]),
         {:ok, network} <- Lifecycle.find(deps, id),
         :ok <- not_deleted(network) do
      {:ok, network, :instance}
    end
  end

  @doc """
  Holds, until the transaction ends, the lock under which the first administrator of `network` is named:
  of two at once only one is made.
  """
  def lock_first_admin(deps, network), do: deps.account_lock.lock("first_admin:" <> network)

  @doc "The open administrator invitations of `network`."
  def open_admin_invitations(deps, network) do
    now = now(deps)
    Enum.filter(deps.invitations.list(network), &(&1.admin and Invitation.open?(&1, now)))
  end

  def has_admin?(deps, network), do: Enum.any?(deps.memberships.list(network), & &1.admin)

  @doc """
  The actor id the admin log names `actor` by in `network`: their membership's, `system`, or `instance-admin`.
  """
  def who(%{kind: :system}, _network, _deps), do: "system"

  def who(actor, network, deps) do
    case deps.memberships.search(Tejente.Shared.Actor.principal_id(actor), network) do
      %{actor_id: actor_id} -> actor_id
      nil -> @instance_admin
    end
  end

  @doc "Writes one entry of the admin log, stamped now unless `attrs` says when."
  def log(deps, network, attrs),
    do: AdminLog.record(deps, network, Map.put_new_lazy(attrs, :at, fn -> now(deps) end))

  @doc """
  OR6: whether a network born from open registration may still send an invitation: those sent and sent again in the
  last 24 hours are in its admin log. Inside the transaction, before anything else is locked: the row of the network
  makes the next one wait. A network of the instance has no limit.
  """
  def daily_limit(_deps, %{origin: :instance}), do: :ok

  def daily_limit(deps, %{id: id}) do
    _locked = deps.repository.lock(id)
    limit = deps.registration.get().invitations_per_day
    since = DateTime.add(now(deps), -86_400 + 1)

    sent =
      Enum.sum_by(
        ["invitation.sent", "invitation.resent"],
        &deps.admin_log.count(id.value, %{event: &1, from: since})
      )

    if sent < limit, do: :ok, else: {:error, {:invitation_limit, limit}}
  end

  @doc "The entry of an invitation: who was invited, as what. Never the e-mail or the token."
  def log_invitation(deps, event, invitation, by) do
    log(deps, invitation.network_id, %{
      event: event,
      by: by,
      on: invitation.actor_id,
      detail: %{
        "invitationId" => invitation.id,
        "kind" => to_string(invitation.kind),
        "roles" => invitation.roles || [],
        "admin" => invitation.admin == true
      }
    })
  end

  @doc "The admin's network, loaded and not deleted, and the admin's membership."
  def admin_of(input, deps) do
    with {:ok, id} <- Lifecycle.parse_id(input[:network]),
         {:ok, network} <- Lifecycle.find(deps, id),
         :ok <- not_deleted(network),
         {:ok, caller} <- NetworkAdmin.authorize(input[:actor], id.value, deps) do
      {:ok, network, caller}
    end
  end

  def not_deleted(%{status: :deleted, id: id}), do: {:error, {:network_deleted, id.value}}
  def not_deleted(_network), do: :ok

  def now(deps), do: deps.clock.utc_now()

  @doc "Whether `actor_id` can still be given in `network`: not taken, not reserved, not promised."
  def actor_free?(deps, network, actor_id, except_invitation \\ nil, except_waiting \\ nil) do
    now = now(deps)

    cond do
      deps.memberships.search_actor(network, actor_id) ->
        {:error, :actor_taken}

      Enum.any?(deps.memberships.list(network), &Membership.called?(&1, actor_id)) ->
        {:error, :actor_taken}

      deps.memberships.actor_reserved?(network, actor_id) ->
        {:error, :actor_reserved}

      # a member of an imported network who waits: their actor is not given to another
      waiting_called?(deps, network, actor_id, except_waiting) ->
        {:error, :actor_taken}

      promised?(deps, network, actor_id, except_invitation, now) ->
        {:error, :actor_taken}

      true ->
        :ok
    end
  end

  @doc "NI11: whether `text` identifies one of those who wait, other than `except`."
  def waiting_called?(deps, network, text, except \\ nil),
    do:
      Enum.any?(
        deps.memberships.awaiting(network),
        &(&1.actor_id != except and waiting?(&1, text))
      )

  @doc """
  NI11: who waits is invited with their own actor id: their e-mail under another one would make them two,
  `{:error, {:awaiting_member, actor_id}}`.
  """
  def not_waiting(deps, network, email, actor_id) do
    wanted = email |> to_string() |> String.trim() |> String.downcase()

    case Enum.find(
           deps.memberships.awaiting(network),
           &(&1.email != nil and String.downcase(&1.email) == wanted and &1.actor_id != actor_id)
         ) do
      nil -> :ok
      member -> {:error, {:awaiting_member, member.actor_id}}
    end
  end

  defp waiting?(member, text) do
    wanted = String.downcase(text)

    wanted == String.downcase(member.actor_id) or
      (member.name != nil and wanted == String.downcase(member.name))
  end

  defp promised?(deps, network, actor_id, except, now) do
    Enum.any?(deps.invitations.list(network), fn i ->
      i.actor_id == actor_id and i.id != except and Invitation.open?(i, now)
    end)
  end

  @doc """
  Validates actor name, kind and roles with the membership rules, and that every role is in the network's
  catalog (RO3): `{:error, {:role_not_in_catalog, roles}}`.
  """
  def valid_member_fields(deps, network, fields) do
    with {:ok, _} <-
           Membership.new(%{
             user_id: "-",
             network_id: network,
             actor_id: fields[:actor_id],
             kind: fields[:kind],
             roles: fields[:roles] || []
           }),
         do: Catalog.ensure(deps, network, fields[:roles] || [])
  end
end
