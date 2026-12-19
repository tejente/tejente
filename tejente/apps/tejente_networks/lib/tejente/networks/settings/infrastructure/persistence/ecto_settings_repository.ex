defmodule Tejente.Networks.Settings.Infrastructure.Persistence.EctoSettingsRepository do
  @moduledoc "Ecto adapter of `SettingsRepository`: one row per network."
  @behaviour Tejente.Networks.Settings.Domain.SettingsRepository

  import Ecto.Query, only: [from: 2]

  alias Tejente.Networks.Settings.Domain.NetworkDefaults
  alias Tejente.Networks.Settings.Infrastructure.Persistence.SettingsSchema
  alias Tejente.Networks.Shared.Infrastructure.Repo

  @fields [:areas, :llm, :quotas, :vault_prefix, :encryption_key_ref]

  @impl true
  def save(settings) do
    settings
    |> SettingsSchema.changeset()
    |> Repo.insert(on_conflict: {:replace, @fields}, conflict_target: :network_id)
    |> case do
      {:ok, _} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  @impl true
  def search(network_id), do: SettingsSchema |> Repo.get(network_id) |> to_domain()

  @impl true
  def update_if_version(settings, expected) do
    {count, _} =
      from(s in SettingsSchema,
        where: s.network_id == ^settings.network_id and coalesce(s.version, 0) == ^expected
      )
      |> Repo.update_all(
        set: [
          areas: settings.areas,
          retired_area_ids: settings.retired_area_ids,
          version: expected + 1
        ]
      )

    if count == 1, do: :ok, else: {:error, :stale_settings}
  end

  @impl true
  def update_sharing(network_id, flags) do
    changes = Map.to_list(Map.take(flags, [:show_member_emails, :email_document_notices]))

    from(s in SettingsSchema, where: s.network_id == ^network_id)
    |> Repo.update_all(set: changes)

    :ok
  end

  @impl true
  def update_network_settings(network_id, changes) do
    changes = changes |> Map.take(NetworkDefaults.fields()) |> Map.to_list()

    if changes != [],
      do:
        from(s in SettingsSchema, where: s.network_id == ^network_id)
        |> Repo.update_all(set: changes)

    :ok
  end

  @impl true
  def delete(network_id) do
    Repo.delete_all(from(s in SettingsSchema, where: s.network_id == ^network_id))
    :ok
  end

  defp to_domain(nil), do: nil
  defp to_domain(row), do: SettingsSchema.to_domain(row)
end
