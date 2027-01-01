defmodule Tejente.Networks.Memberships.Infrastructure.Persistence.EctoMembershipRepository do
  @moduledoc "Ecto adapter of `MembershipRepository`: one per (network, user) and one per (network, actor id)."
  @behaviour Tejente.Networks.Memberships.Domain.MembershipRepository

  import Ecto.Query, only: [from: 2]

  alias Tejente.Networks.Memberships.Domain.Membership

  alias Tejente.Networks.Memberships.Infrastructure.Persistence.{
    AssignmentHistorySchema,
    MembershipSchema
  }

  alias Tejente.Networks.Shared.Infrastructure.Repo

  @impl true
  def save(%Membership{} = m) do
    m
    |> MembershipSchema.changeset()
    |> Repo.insert()
    |> case do
      {:ok, _} -> :ok
      {:error, %{errors: [actor_id: _]}} -> {:error, {:already_exists, Membership, m.actor_id}}
      {:error, %{errors: [user_id: _]}} -> {:error, {:already_exists, Membership, m.user_id}}
      {:error, reason} -> {:error, reason}
    end
  end

  @impl true
  def search(user_id, network_id),
    do: MembershipSchema |> Repo.get_by(user_id: user_id, network_id: network_id) |> to_domain()

  @impl true
  def search_actor(network_id, actor_id),
    do: MembershipSchema |> Repo.get_by(network_id: network_id, actor_id: actor_id) |> to_domain()

  @impl true
  def list(network_id) do
    from(m in MembershipSchema, where: m.network_id == ^network_id, order_by: [m.actor_id])
    |> Repo.all()
    |> Enum.map(&MembershipSchema.to_domain/1)
  end

  @impl true
  def networks_with_admin do
    from(m in MembershipSchema, where: m.admin, distinct: true, select: m.network_id)
    |> Repo.all()
  end

  @impl true
  def list_for_user(user_id) do
    from(m in MembershipSchema, where: m.user_id == ^user_id, order_by: [m.network_id])
    |> Repo.all()
    |> Enum.map(&MembershipSchema.to_domain/1)
  end

  @impl true
  def update(%Membership{} = m) do
    set =
      m
      |> MembershipSchema.columns()
      |> Map.take([:kind, :roles, :admin, :name, :role_until, :role_reason])
      |> Map.to_list()

    {count, _} =
      from(r in MembershipSchema,
        where: r.network_id == ^m.network_id and r.user_id == ^m.user_id
      )
      |> Repo.update_all(set: set)

    if count == 1, do: :ok, else: {:error, :not_found}
  end

  @impl true
  def set_wake(network_id, user_id, wake) do
    {count, _} =
      from(r in MembershipSchema,
        where: r.network_id == ^network_id and r.user_id == ^user_id
      )
      |> Repo.update_all(set: [wake_on_handoff: wake])

    if count == 1, do: :ok, else: {:error, :not_found}
  end

  @impl true
  def list_locked(network_id) do
    from(m in MembershipSchema,
      where: m.network_id == ^network_id,
      order_by: [m.actor_id],
      lock: "FOR UPDATE"
    )
    |> Repo.all()
    |> Enum.map(&MembershipSchema.to_domain/1)
  end

  @impl true
  def delete(network_id, user_id) do
    {count, _} =
      Repo.delete_all(
        from(m in MembershipSchema, where: m.network_id == ^network_id and m.user_id == ^user_id)
      )

    if count == 1, do: :ok, else: {:error, :not_found}
  end

  @impl true
  def reserve_actor(network_id, actor_id) do
    Repo.insert_all("reserved_actors", [%{network_id: network_id, actor_id: actor_id}],
      prefix: "networks",
      on_conflict: :nothing
    )

    :ok
  end

  @impl true
  def actor_reserved?(network_id, actor_id) do
    Repo.exists?(
      from(r in "reserved_actors",
        prefix: "networks",
        where: r.network_id == ^network_id and r.actor_id == ^actor_id
      )
    )
  end

  @impl true
  def awaiting(network_id) do
    from(a in "awaiting_members",
      prefix: "networks",
      where: a.network_id == ^network_id,
      order_by: a.actor_id,
      select: map(a, [:actor_id, :name, :kind, :roles, :admin, :email, :role_until, :role_reason])
    )
    |> Repo.all()
    |> Enum.map(fn row ->
      %{row | kind: kind(row.kind), role_until: until(row.role_until)}
    end)
  end

  defp kind("agent"), do: :agent
  defp kind(_), do: :person

  defp until(map) do
    for {role, iso} <- map || %{},
        {:ok, at, _} <- [DateTime.from_iso8601(iso)],
        into: %{},
        do: {role, at}
  end

  @impl true
  def update_awaiting_email(network_id, actor_id, email) do
    Repo.update_all(
      from(a in "awaiting_members",
        prefix: "networks",
        where: a.network_id == ^network_id and a.actor_id == ^actor_id
      ),
      set: [email: email]
    )

    :ok
  end

  @impl true
  def remove_awaiting(network_id, actor_id) do
    Repo.delete_all(
      from(a in "awaiting_members",
        prefix: "networks",
        where: a.network_id == ^network_id and a.actor_id == ^actor_id
      )
    )

    :ok
  end

  @impl true
  def delete_all(network_id) do
    Repo.delete_all(
      from(a in "awaiting_members", prefix: "networks", where: a.network_id == ^network_id)
    )

    Repo.delete_all(
      from(r in "reserved_actors", prefix: "networks", where: r.network_id == ^network_id)
    )

    Repo.delete_all(from(h in AssignmentHistorySchema, where: h.network_id == ^network_id))

    Repo.delete_all(from(m in MembershipSchema, where: m.network_id == ^network_id))
    :ok
  end

  @impl true
  def record_assignment(entry) do
    entry = Map.merge(entry, %{at: usec(entry[:at]), until: usec(entry[:until])})

    AssignmentHistorySchema
    |> struct!(entry)
    |> Ecto.Changeset.change()
    |> Ecto.Changeset.unique_constraint(:request_id,
      name: :role_assignment_history_request_index
    )
    |> Repo.insert()
    |> case do
      {:ok, _} -> :ok
      {:error, _} -> {:error, :duplicate_request}
    end
  end

  @impl true
  def assignment_request(network_id, request_id) do
    AssignmentHistorySchema
    |> Repo.get_by(network_id: network_id, request_id: request_id)
    |> entry()
  end

  @impl true
  def assignment_history(network_id, filters \\ []) do
    query =
      from(h in AssignmentHistorySchema,
        where: h.network_id == ^network_id,
        order_by: [desc: h.id]
      )

    query =
      case filters[:actor_id] do
        nil -> query
        actor_id -> from(h in query, where: h.actor_id == ^actor_id)
      end

    query =
      case filters[:role_id] do
        nil -> query
        role_id -> from(h in query, where: h.role_id == ^role_id)
      end

    query =
      case filters[:limit] do
        nil -> query
        limit -> from(h in query, limit: ^limit)
      end

    query |> Repo.all() |> Enum.map(&entry/1)
  end

  defp entry(nil), do: nil

  defp entry(row),
    do:
      Map.take(row, [
        :network_id,
        :id,
        :actor_id,
        :role_id,
        :action,
        :by,
        :reason,
        :until,
        :request_id,
        :at
      ])

  # Ecto `:utc_datetime_usec` columns demand the usec precision flag; ISO input may lack it.
  defp usec(nil), do: nil
  defp usec(%DateTime{microsecond: {usec, _}} = at), do: %{at | microsecond: {usec, 6}}
  defp usec(other), do: other

  defp to_domain(nil), do: nil
  defp to_domain(row), do: MembershipSchema.to_domain(row)
end
