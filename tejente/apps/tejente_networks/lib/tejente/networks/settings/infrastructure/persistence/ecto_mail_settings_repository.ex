defmodule Tejente.Networks.Settings.Infrastructure.Persistence.EctoMailSettingsRepository do
  @moduledoc "Ecto adapter of `MailSettingsRepository`: one row per network."
  @behaviour Tejente.Networks.Settings.Domain.MailSettingsRepository

  import Ecto.Query, only: [from: 2]

  alias Tejente.Networks.Settings.Domain.MailSettings
  alias Tejente.Networks.Settings.Infrastructure.Persistence.MailSettingsSchema
  alias Tejente.Networks.Shared.Infrastructure.Repo

  @same [
    :network_id,
    :provider,
    :host,
    :port,
    :encryption,
    :username,
    :secret,
    :failed_at,
    :failure,
    :updated_at
  ]

  @impl true
  def get(network_id) do
    case Repo.get(MailSettingsSchema, network_id) do
      nil -> nil
      row -> settings(row)
    end
  end

  @impl true
  def list, do: MailSettingsSchema |> Repo.all() |> Enum.map(&settings/1)

  defp settings(row),
    do: struct!(MailSettings, row |> Map.take(@same) |> Map.put(:from, row.sender))

  @impl true
  def save(%MailSettings{} = settings) do
    row =
      struct!(MailSettingsSchema, settings |> Map.take(@same) |> Map.put(:sender, settings.from))

    Repo.insert!(row,
      on_conflict: {:replace_all_except, [:network_id]},
      conflict_target: :network_id
    )

    :ok
  end

  @impl true
  def delete(network_id) do
    Repo.delete_all(from(m in MailSettingsSchema, where: m.network_id == ^network_id))
    :ok
  end

  @impl true
  def mark_failed(network_id, revision, at, reason) do
    revision |> of(network_id) |> Repo.update_all(set: [failed_at: at, failure: reason])
    :ok
  end

  @impl true
  def clear_failure(network_id, revision) do
    from(m in of(revision, network_id), where: not is_nil(m.failed_at))
    |> Repo.update_all(set: [failed_at: nil, failure: nil])

    :ok
  end

  defp of(revision, network_id),
    do:
      from(m in MailSettingsSchema,
        where: m.network_id == ^network_id and m.updated_at == ^revision
      )
end
