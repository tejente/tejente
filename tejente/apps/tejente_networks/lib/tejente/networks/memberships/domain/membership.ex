defmodule Tejente.Networks.Memberships.Domain.Membership do
  @moduledoc """
  A user's place in one network (ADR-032): the domain actor id it acts as, its
  kind (`person` or `agent`) and its domain roles (`role:site-manager`…). Owners
  stay roles, never persons. The instance admin has no membership.
  """
  @enforce_keys [:user_id, :network_id, :actor_id, :kind]
  # `admin`: the member may manage the areas and members of this network (not its life cycle, and it
  # does not read claims by being admin).
  # `name`: how the member is identified in this network (MB5); without one the actor id stands for it.
  # `joined_at`: when the membership was stored (set by the database, `nil` for a member from before it existed).
  # `wake_on_handoff`: the member wants `whoami` to offer the listener (MC19).
  # `role_until`: optional end of each role assignment (`role id => DateTime`); a role without one never expires.
  # `role_reason`: why each role was granted, kept beside the assignment; the full history is in the repository.
  defstruct [
    :user_id,
    :network_id,
    :actor_id,
    :kind,
    :name,
    :joined_at,
    roles: [],
    admin: false,
    wake_on_handoff: false,
    role_until: %{},
    role_reason: %{}
  ]

  @type kind :: :person | :agent
  @type t :: %__MODULE__{}

  @role ~r/^role:[a-z0-9][a-z0-9-]*$/
  @actor ~r/^[a-z0-9][a-z0-9:_-]*$/
  @admin_role "role:admin"
  @max_reason 500

  @doc "The role that owns every area and cannot be left uncovered (SPRINT-030)."
  def admin_role, do: @admin_role

  def max_reason, do: @max_reason

  @doc "The name a member is shown by."
  @spec display_name(t()) :: String.t()
  def display_name(%__MODULE__{name: nil, actor_id: actor_id}), do: actor_id
  def display_name(%__MODULE__{name: name}), do: name

  @doc """
  A name as it is stored: trimmed, `nil` when blank. It may not look like an e-mail or a role,
  so that naming a recipient is never ambiguous.
  """
  @spec name(term()) :: {:ok, String.t() | nil} | {:error, {:invalid, module(), :name}}
  def name(nil), do: {:ok, nil}

  def name(value) when is_binary(value) do
    case String.trim(value) do
      "" ->
        {:ok, nil}

      name ->
        if String.length(name) <= 60 and not String.contains?(name, "@") and
             not String.starts_with?(String.downcase(name), "role:"),
           do: {:ok, name},
           else: invalid(:name)
    end
  end

  def name(_other), do: invalid(:name)

  @doc "Whether `text` already identifies `member`, ignoring case."
  @spec called?(t(), String.t()) :: boolean()
  def called?(%__MODULE__{} = member, text) do
    wanted = String.downcase(text)

    wanted == String.downcase(member.actor_id) or
      (member.name != nil and wanted == String.downcase(member.name))
  end

  @spec new(map()) :: {:ok, t()} | {:error, {:invalid, module(), atom()}}
  def new(fields) do
    case Enum.find([:user_id, :actor_id, :kind, :roles], &(!valid?(&1, fields[&1]))) do
      nil ->
        {:ok,
         struct!(
           __MODULE__,
           fields
           |> Map.take([:user_id, :network_id, :actor_id, :kind])
           |> Map.put(:roles, fields[:roles] || [])
           |> Map.put(:admin, fields[:admin] == true)
           |> Map.put(:role_until, fields[:role_until] || %{})
           |> Map.put(:role_reason, fields[:role_reason] || %{})
         )}

      field ->
        invalid(field)
    end
  end

  defp valid?(:user_id, id), do: is_binary(id) and id != ""

  defp valid?(:actor_id, id),
    do: is_binary(id) and Regex.match?(@actor, id) and not String.starts_with?(id, "role:")

  defp valid?(:kind, kind), do: kind in [:person, :agent]

  defp valid?(:roles, roles),
    do:
      is_list(roles || []) and
        Enum.all?(roles || [], &(is_binary(&1) and Regex.match?(@role, &1)))

  defp invalid(field), do: {:error, {:invalid, __MODULE__, field}}

  @doc """
  The roles of the member that are in force at `now`: a role with an end date stops applying the instant it
  is reached (`until <= now`), with no sweep needed.
  """
  @spec active_roles(t(), DateTime.t()) :: [String.t()]
  def active_roles(%__MODULE__{} = member, now),
    do: Enum.filter(member.roles, &role_active?(member, &1, now))

  @doc "Whether `member` holds `role` and its assignment has not ended at `now`."
  @spec role_active?(t(), String.t(), DateTime.t()) :: boolean()
  def role_active?(%__MODULE__{} = member, role, now),
    do: role in member.roles and current?(member.role_until[role], now)

  @doc "The end date of an assignment (nil when it does not expire or is not held)."
  @spec role_until(t(), String.t()) :: DateTime.t() | nil
  def role_until(%__MODULE__{} = member, role), do: member.role_until[role]

  @doc "The reason kept with an assignment (nil when none was given)."
  @spec role_reason(t(), String.t()) :: String.t() | nil
  def role_reason(%__MODULE__{} = member, role), do: member.role_reason[role]

  @doc "Whether the member is an active holder of `role:admin`."
  @spec active_admin?(t(), DateTime.t()) :: boolean()
  def active_admin?(%__MODULE__{} = member, now), do: role_active?(member, @admin_role, now)

  @doc "Whether the member is an active holder of `role:admin` that does not expire."
  @spec permanent_admin?(t(), DateTime.t()) :: boolean()
  def permanent_admin?(%__MODULE__{} = member, now),
    do: active_admin?(member, now) and is_nil(member.role_until[@admin_role])

  @doc "`{:ok, DateTime | nil}` for an optional end date: it must be a future ISO 8601 date-time."
  @spec normalize_until(term(), DateTime.t()) ::
          {:ok, DateTime.t() | nil} | {:error, {:invalid, module(), :until}}
  def normalize_until(nil, _now), do: {:ok, nil}
  def normalize_until("", _now), do: {:ok, nil}

  def normalize_until(%DateTime{} = until, now),
    do: if(DateTime.compare(until, now) == :gt, do: {:ok, until}, else: invalid(:until))

  def normalize_until(iso, now) when is_binary(iso) do
    case DateTime.from_iso8601(iso) do
      {:ok, until, _offset} -> normalize_until(until, now)
      _ -> invalid(:until)
    end
  end

  def normalize_until(_other, _now), do: invalid(:until)

  @doc "`{:ok, reason | nil}`: trimmed, nil when blank, at most 500 characters."
  @spec normalize_reason(term()) ::
          {:ok, String.t() | nil} | {:error, {:invalid, module(), :reason}}
  def normalize_reason(nil), do: {:ok, nil}

  def normalize_reason(text) when is_binary(text) do
    case String.trim(text) do
      "" ->
        {:ok, nil}

      trimmed ->
        if String.length(trimmed) <= @max_reason, do: {:ok, trimmed}, else: invalid(:reason)
    end
  end

  def normalize_reason(_other), do: invalid(:reason)

  @doc """
  Grants `roles` with optional `until` and `reason` (pure). A role already held and in force changes nothing;
  `reason` is mandatory to grant `role:admin`. Returns `{:ok, member, granted roles}`.
  """
  @spec grant_roles(t(), [String.t()], keyword(), DateTime.t()) ::
          {:ok, t(), [String.t()]} | {:error, {:invalid, module(), atom()}}
  def grant_roles(%__MODULE__{} = member, roles, opts, now) do
    with {:ok, roles} <- role_list(roles, false),
         {:ok, until} <- normalize_until(opts[:until], now),
         {:ok, reason} <- normalize_reason(opts[:reason]),
         :ok <- reason_for_admin(roles, reason) do
      {next, granted} = apply_grants(member, roles, until, reason, now)
      {:ok, next, granted}
    end
  end

  defp apply_grants(member, roles, until, reason, now) do
    Enum.reduce(roles, {member, []}, fn role, acc ->
      grant_one(role, acc, until, reason, now)
    end)
  end

  defp grant_one(role, {member, granted}, until, reason, now) do
    if role_active?(member, role, now),
      do: {member, granted},
      else: {put_role(member, role, until, reason), granted ++ [role]}
  end

  @doc """
  Revokes `roles` that are in force (pure); a role the member does not hold changes nothing. Returns
  `{:ok, member, revoked roles}`.
  """
  @spec revoke_roles(t(), [String.t()], DateTime.t()) ::
          {:ok, t(), [String.t()]} | {:error, {:invalid, module(), :roles}}
  def revoke_roles(%__MODULE__{} = member, roles, now) do
    with {:ok, roles} <- role_list(roles, false) do
      revoked = Enum.filter(roles, &role_active?(member, &1, now))

      {:ok,
       %{
         member
         | roles: member.roles -- revoked,
           role_until: Map.drop(member.role_until, revoked),
           role_reason: Map.drop(member.role_reason, revoked)
       }, revoked}
    end
  end

  @doc """
  Replaces the role list (the `roles` form of `UpdateMember`), preserving the end date and reason of the
  roles that were already in force; a role that enters now starts with no stale end or reason. Adding
  `role:admin` needs a `reason` (same rule as `grant_roles/4`), so a plain call without that rule refuses it.
  Returns `{:ok, member, added, removed}` with the roles that actually entered or left in force.
  """
  @spec set_roles(t(), [String.t()], DateTime.t()) ::
          {:ok, t(), [String.t()], [String.t()]}
          | {:error, {:invalid, module(), atom()}}
  def set_roles(%__MODULE__{} = member, roles, now), do: set_roles(member, roles, [], now)

  @spec set_roles(t(), [String.t()], keyword(), DateTime.t()) ::
          {:ok, t(), [String.t()], [String.t()]}
          | {:error, {:invalid, module(), atom()}}
  def set_roles(%__MODULE__{} = member, roles, opts, now) do
    with {:ok, roles} <- role_list(roles, true),
         {:ok, reason} <- normalize_reason(opts[:reason]) do
      replace_roles(member, roles, reason, now)
    end
  end

  defp replace_roles(member, roles, reason, now) do
    before = active_roles(member, now)
    added = roles -- before
    removed = before -- roles

    with :ok <- reason_for_admin(added, reason) do
      kept = Enum.filter(roles, &(&1 in before))

      next = %{
        member
        | roles: roles,
          role_until: Map.take(member.role_until, kept),
          role_reason: reasons_for(added, Map.take(member.role_reason, kept), reason)
      }

      {:ok, next, added, removed}
    end
  end

  defp reasons_for(_added, kept, nil), do: kept
  defp reasons_for(added, kept, reason), do: Enum.reduce(added, kept, &Map.put(&2, &1, reason))

  @doc "Removes from the member every role whose end date has been reached, with what it was and its end."
  @spec expire_roles(t(), DateTime.t()) ::
          {t(), [%{role_id: String.t(), until: DateTime.t(), reason: String.t() | nil}]}
  def expire_roles(%__MODULE__{} = member, now) do
    expired = for role <- member.roles, not role_active?(member, role, now), do: role

    details =
      for role <- expired,
          do: %{role_id: role, until: member.role_until[role], reason: member.role_reason[role]}

    next = %{
      member
      | roles: member.roles -- expired,
        role_until: Map.drop(member.role_until, expired),
        role_reason: Map.drop(member.role_reason, expired)
    }

    {next, details}
  end

  defp put_role(member, role, until, reason) do
    roles = if role in member.roles, do: member.roles, else: member.roles ++ [role]

    untils =
      if until,
        do: Map.put(member.role_until, role, until),
        else: Map.delete(member.role_until, role)

    reasons =
      if reason,
        do: Map.put(member.role_reason, role, reason),
        else: Map.delete(member.role_reason, role)

    %{member | roles: roles, role_until: untils, role_reason: reasons}
  end

  defp role_list(roles, allow_empty?) do
    cond do
      not is_list(roles) -> invalid(:roles)
      roles == [] and not allow_empty? -> invalid(:roles)
      Enum.all?(roles, &(is_binary(&1) and Regex.match?(@role, &1))) -> {:ok, Enum.uniq(roles)}
      true -> invalid(:roles)
    end
  end

  defp reason_for_admin(roles, nil) do
    if @admin_role in roles, do: invalid(:reason), else: :ok
  end

  defp reason_for_admin(_roles, _reason), do: :ok

  defp current?(nil, _now), do: true
  defp current?(%DateTime{} = until, now), do: DateTime.compare(until, now) == :gt
  defp current?(iso, now) when is_binary(iso), do: current?(parse(iso), now)
  defp current?(_other, _now), do: true

  defp parse(iso) do
    case DateTime.from_iso8601(iso) do
      {:ok, until, _} -> until
      _ -> nil
    end
  end
end
