defmodule Tejente.Networks.Roles.Infrastructure.Persistence.RoleSchema do
  @moduledoc false
  use Ecto.Schema
  import Ecto.Changeset

  alias Tejente.Networks.Roles.Domain.Role

  @schema_prefix "networks"
  @primary_key false
  schema "roles" do
    field :network_id, :string, primary_key: true
    field :id, :string, primary_key: true
    field :name, :string
    field :description, :string
    field :state, :string, default: "active"
    field :template, :string
    field :archived_at, :utc_datetime_usec
    field :area_scope, :string
    field :area_level, :string
    timestamps(type: :utc_datetime_usec)
  end

  def changeset(%Role{} = role) do
    %__MODULE__{}
    |> change(columns(role))
    |> unique_constraint(:id, name: :roles_pkey)
    |> unique_constraint(:name, name: :roles_network_id_lower_name_index)
  end

  @doc "The columns of a role: its state and scope as text."
  def columns(%Role{} = role) do
    role
    |> Map.from_struct()
    |> Map.update!(:state, &Atom.to_string/1)
    |> Map.update!(:area_scope, &(&1 && Atom.to_string(&1)))
  end

  def to_domain(%__MODULE__{} = row),
    do: %Role{
      network_id: row.network_id,
      id: row.id,
      name: row.name,
      description: row.description,
      state: state(row.state),
      template: row.template,
      archived_at: row.archived_at,
      area_scope: scope(row.area_scope),
      area_level: row.area_level
    }

  defp state("archived"), do: :archived
  defp state(_), do: :active

  defp scope("all"), do: :all
  defp scope("internal"), do: :internal
  defp scope(_), do: nil
end
