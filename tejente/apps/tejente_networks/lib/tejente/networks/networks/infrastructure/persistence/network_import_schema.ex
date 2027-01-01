defmodule Tejente.Networks.Networks.Infrastructure.Persistence.NetworkImportSchema do
  @moduledoc false
  use Ecto.Schema

  alias Tejente.Networks.Networks.Domain.NetworkImport

  @schema_prefix "networks"
  @primary_key {:id, :string, autogenerate: false}
  schema "network_imports" do
    field :request_id, :string
    field :requested_by, :string
    field :state, :string
    field :size, :integer
    field :email, :string
    field :requested_network_id, :string
    field :network_id, :string
    field :administrator, :string
    field :holder, :string
    field :lease_until, :utc_datetime_usec
    field :epoch, :integer, default: 0
    field :failure, :string
    field :detail, :string
    field :progress, :string
    field :upload_removed, :boolean, default: false
    field :protection, :map, redact: true
    timestamps(type: :utc_datetime_usec)
  end

  def to_row(%NetworkImport{} = job),
    do:
      job
      |> Map.from_struct()
      |> Map.drop([:inserted_at, :updated_at])
      |> Map.update!(:state, &Atom.to_string/1)

  def to_domain(%__MODULE__{} = row) do
    fields = row |> Map.from_struct() |> Map.delete(:__meta__)
    struct!(NetworkImport, Map.update!(fields, :state, &state/1))
  end

  defp state("uploading"), do: :uploading
  defp state("queued"), do: :queued
  defp state("running"), do: :running
  defp state("activated"), do: :activated
  defp state("done"), do: :done
  defp state("failed"), do: :failed
  defp state("cancelled"), do: :cancelled
end
