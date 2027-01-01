defmodule Tejente.Networks.Networks.Infrastructure.Persistence.NetworkSchema do
  @moduledoc false
  use Ecto.Schema
  import Ecto.Changeset

  alias Tejente.Networks.Networks.Domain.Network

  @schema_prefix "networks"
  @primary_key {:id, :string, autogenerate: false}
  schema "networks" do
    field :name, :string
    field :status, :string
    field :onboarding_ended_at, :utc_datetime_usec
    field :own_ai_key_required, :boolean, default: false
    field :origin, :string, default: "instance"
    field :opened_by, :string
    field :importing_job, :string
    timestamps(type: :utc_datetime_usec)
  end

  def changeset(%Network{} = network), do: change(%__MODULE__{}, Network.to_primitives(network))

  def to_domain(%__MODULE__{} = row),
    do:
      Network.restore(
        Map.take(row, [
          :id,
          :name,
          :status,
          :onboarding_ended_at,
          :own_ai_key_required,
          :origin,
          :opened_by
        ])
      )
end
