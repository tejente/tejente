defmodule Tejente.Networks.Networks.Infrastructure.Persistence.EctoRegistrationRepository do
  @moduledoc "Ecto adapter of `RegistrationRepository`: a single row."
  @behaviour Tejente.Networks.Networks.Domain.RegistrationRepository

  alias Tejente.Networks.Networks.Domain.Registration
  alias Tejente.Networks.Networks.Infrastructure.Persistence.RegistrationSchema
  alias Tejente.Networks.Shared.Infrastructure.Repo

  @id "instance"

  @impl true
  def get do
    case Repo.get(RegistrationSchema, @id) do
      nil -> %Registration{}
      row -> struct!(Registration, Map.take(row, fields()))
    end
  end

  @impl true
  def save(%Registration{} = registration) do
    values = Map.take(registration, fields())

    Repo.insert!(
      struct!(RegistrationSchema, Map.merge(values, %{id: @id, updated_at: DateTime.utc_now()})),
      on_conflict: {:replace_all_except, [:id]},
      conflict_target: :id
    )

    :ok
  end

  defp fields, do: [:open, :ai_monthly_cap_usd | Registration.limits()]
end
