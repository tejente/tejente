defmodule Tejente.Networks.Roles.Infrastructure.Persistence.EctoRoleRepository do
  @moduledoc "Ecto adapter of `RoleRepository`: one row per (network, role id)."
  @behaviour Tejente.Networks.Roles.Domain.RoleRepository

  import Ecto.Query, only: [from: 2]

  alias Tejente.Networks.Roles.Domain.Role

  alias Tejente.Networks.Roles.Infrastructure.Persistence.{
    CellSchema,
    HistorySchema,
    RoleSchema,
    VisibilitySchema
  }

  alias Tejente.Networks.Shared.Infrastructure.Repo

  @impl true
  def save(%Role{} = role) do
    role
    |> RoleSchema.changeset()
    |> Repo.insert()
    |> case do
      {:ok, _} -> :ok
      {:error, %{errors: [id: _]}} -> {:error, {:already_exists, Role, role.id}}
      {:error, %{errors: [name: _]}} -> {:error, {:already_exists, Role, role.id}}
      {:error, reason} -> {:error, reason}
    end
  end

  @impl true
  def update(%Role{} = role) do
    {count, _} =
      from(r in RoleSchema, where: r.network_id == ^role.network_id and r.id == ^role.id)
      |> Repo.update_all(
        set:
          role
          |> RoleSchema.columns()
          |> Map.take([:name, :description, :state, :archived_at])
          |> Map.put(:updated_at, DateTime.utc_now())
          |> Map.to_list()
      )

    if count == 1, do: :ok, else: {:error, :not_found}
  end

  @impl true
  def get(network_id, id),
    do: RoleSchema |> Repo.get_by(network_id: network_id, id: id) |> to_domain()

  @impl true
  def get_locked(network_id, id) do
    from(r in RoleSchema,
      where: r.network_id == ^network_id and r.id == ^id,
      lock: "FOR UPDATE"
    )
    |> Repo.one()
    |> to_domain()
  end

  @impl true
  def list(network_id) do
    from(r in RoleSchema, where: r.network_id == ^network_id, order_by: [r.name, r.id])
    |> Repo.all()
    |> Enum.map(&RoleSchema.to_domain/1)
  end

  @impl true
  def delete(network_id, id) do
    Repo.delete_all(
      from(c in CellSchema, where: c.network_id == ^network_id and c.role_id == ^id)
    )

    {count, _} =
      Repo.delete_all(from(r in RoleSchema, where: r.network_id == ^network_id and r.id == ^id))

    if count == 1, do: :ok, else: {:error, :not_found}
  end

  @impl true
  def delete_all(network_id) do
    for schema <- [CellSchema, VisibilitySchema, HistorySchema, RoleSchema],
        do: Repo.delete_all(from(r in schema, where: r.network_id == ^network_id))

    :ok
  end

  @impl true
  def cells(network_id) do
    from(c in CellSchema,
      where: c.network_id == ^network_id,
      select: {{c.role_id, c.area_id}, c.level}
    )
    |> Repo.all()
    |> Map.new()
  end

  @impl true
  def put_cell(network_id, role_id, area_id, nil) do
    Repo.delete_all(
      from(c in CellSchema,
        where: c.network_id == ^network_id and c.role_id == ^role_id and c.area_id == ^area_id
      )
    )

    :ok
  end

  def put_cell(network_id, role_id, area_id, level) do
    Repo.insert!(
      %CellSchema{network_id: network_id, role_id: role_id, area_id: area_id, level: level},
      on_conflict: {:replace, [:level]},
      conflict_target: [:network_id, :role_id, :area_id]
    )

    :ok
  end

  @impl true
  def visibility(network_id) do
    from(v in VisibilitySchema,
      where: v.network_id == ^network_id,
      select: {v.area_id, v.visibility}
    )
    |> Repo.all()
    |> Map.new()
  end

  @impl true
  def put_visibility(network_id, area_id, nil) do
    Repo.delete_all(
      from(v in VisibilitySchema, where: v.network_id == ^network_id and v.area_id == ^area_id)
    )

    :ok
  end

  def put_visibility(network_id, area_id, visibility) do
    Repo.insert!(
      %VisibilitySchema{network_id: network_id, area_id: area_id, visibility: visibility},
      on_conflict: {:replace, [:visibility]},
      conflict_target: [:network_id, :area_id]
    )

    :ok
  end

  @impl true
  def record(entry) do
    HistorySchema
    |> struct!(entry)
    |> Ecto.Changeset.change()
    |> Ecto.Changeset.unique_constraint(:request_id, name: :role_history_request_index)
    |> Repo.insert()
    |> case do
      {:ok, _} -> :ok
      {:error, _} -> {:error, :duplicate_request}
    end
  end

  @impl true
  def request(network_id, request_id) do
    HistorySchema |> Repo.get_by(network_id: network_id, request_id: request_id) |> entry()
  end

  @impl true
  def history(network_id, role_id, limit) do
    from(h in HistorySchema,
      where: h.network_id == ^network_id and h.role_id == ^role_id,
      order_by: [desc: h.id],
      limit: ^limit
    )
    |> Repo.all()
    |> Enum.map(&entry/1)
  end

  defp entry(nil), do: nil

  defp entry(row),
    do:
      Map.take(row, [
        :network_id,
        :role_id,
        :actor_id,
        :action,
        :reason,
        :changes,
        :request_id,
        :at
      ])

  defp to_domain(nil), do: nil
  defp to_domain(row), do: RoleSchema.to_domain(row)
end
