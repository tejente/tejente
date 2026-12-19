defmodule Tejente.Networks.Roles.Infrastructure.Persistence.VisibilitySchema do
  @moduledoc false
  use Ecto.Schema

  @schema_prefix "networks"
  @primary_key false
  schema "area_visibility" do
    field :network_id, :string, primary_key: true
    field :area_id, :string, primary_key: true
    field :visibility, :string
  end
end
