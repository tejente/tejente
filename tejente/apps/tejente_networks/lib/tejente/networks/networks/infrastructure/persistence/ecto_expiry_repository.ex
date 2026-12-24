defmodule Tejente.Networks.Networks.Infrastructure.Persistence.EctoExpiryRepository do
  @moduledoc "Ecto adapter of `ExpiryRepository`: a row for each network with a date."
  @behaviour Tejente.Networks.Networks.Domain.ExpiryRepository

  import Ecto.Query, only: [from: 2]

  alias Tejente.Networks.Networks.Domain.Expiry
  alias Tejente.Networks.Networks.Infrastructure.Persistence.ExpirySchema
  alias Tejente.Networks.Shared.Infrastructure.Repo

  @impl true
  def get(network_id), do: ExpirySchema |> Repo.get(network_id) |> to_domain()

  @impl true
  def list,
    do: from(e in ExpirySchema, order_by: e.network_id) |> Repo.all() |> Enum.map(&to_domain/1)

  @impl true
  def save(%Expiry{} = expiry) do
    values = expiry |> Map.from_struct() |> Map.new(fn {key, value} -> {key, usec(value)} end)

    Repo.insert!(struct!(ExpirySchema, values),
      on_conflict: {:replace_all_except, [:network_id]},
      conflict_target: :network_id
    )

    :ok
  end

  @impl true
  def delete(network_id) do
    from(e in ExpirySchema, where: e.network_id == ^network_id) |> Repo.delete_all()
    :ok
  end

  defp to_domain(nil), do: nil

  defp to_domain(row),
    do: struct!(Expiry, row |> Map.from_struct() |> Map.delete(:__meta__))

  # the columns keep microseconds
  defp usec(%DateTime{microsecond: {usec, _}} = at), do: %{at | microsecond: {usec, 6}}
  defp usec(value), do: value
end
