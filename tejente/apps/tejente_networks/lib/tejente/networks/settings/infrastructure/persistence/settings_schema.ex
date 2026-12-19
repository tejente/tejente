defmodule Tejente.Networks.Settings.Infrastructure.Persistence.SettingsSchema do
  @moduledoc """
  Settings are JSON by contract (the `network.json` seed): areas, LLM settings
  and quotas come back with string keys, exactly as they were read from the seed.
  """
  use Ecto.Schema
  import Ecto.Changeset

  alias Tejente.Networks.Settings.Domain.Settings

  @schema_prefix "networks"
  @primary_key {:network_id, :string, autogenerate: false}
  schema "settings" do
    field :areas, Tejente.Networks.Settings.Infrastructure.Persistence.JsonList, default: []
    field :llm, :map, default: %{}
    field :quotas, :map, default: %{}
    field :vault_prefix, :string
    field :encryption_key_ref, :string
    field :retired_area_ids, {:array, :string}, default: []
    field :version, :integer, default: 0
    field :show_member_emails, :boolean, default: false
    field :email_document_notices, :boolean, default: false
    field :description, :string
    field :default_ttl, :string
    field :default_level, :string
    field :escalation_deadline, :string
    field :expiry_warning, :string
    field :pointer_freshness_days, :integer
    field :pointer_unanswered_days, :integer
    field :pointer_suggestion_threshold, :float
  end

  def changeset(%Settings{} = settings),
    do: change(%__MODULE__{}, settings |> Map.from_struct())

  # Rows written before the area administration have `null` in the two newest columns.
  def to_domain(%__MODULE__{} = row) do
    fields = Map.take(row, Settings.__info__(:struct) |> Enum.map(& &1.field))

    struct!(Settings, %{
      fields
      | retired_area_ids: row.retired_area_ids || [],
        version: row.version || 0,
        show_member_emails: row.show_member_emails == true,
        email_document_notices: row.email_document_notices == true
    })
  end
end
