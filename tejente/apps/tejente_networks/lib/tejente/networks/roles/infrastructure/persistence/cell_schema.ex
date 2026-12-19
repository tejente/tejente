defmodule Tejente.Networks.Roles.Infrastructure.Persistence.CellSchema do
  @moduledoc false
  use Ecto.Schema

  @schema_prefix "networks"
  @primary_key false
  schema "role_area_levels" do
    field :network_id, :string, primary_key: true
    field :role_id, :string, primary_key: true
    field :area_id, :string, primary_key: true
    field :level, :string
  end
end
