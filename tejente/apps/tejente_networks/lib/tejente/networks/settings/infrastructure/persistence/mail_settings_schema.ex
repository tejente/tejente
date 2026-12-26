defmodule Tejente.Networks.Settings.Infrastructure.Persistence.MailSettingsSchema do
  @moduledoc false
  use Ecto.Schema

  @schema_prefix "networks"
  @primary_key {:network_id, :string, autogenerate: false}
  schema "mail_settings" do
    field :provider, :string
    field :sender, :string
    field :host, :string
    field :port, :integer
    field :encryption, :string
    field :username, :string
    field :secret, :binary, redact: true
    field :failed_at, :utc_datetime_usec
    field :failure, :string
    field :updated_at, :utc_datetime_usec
  end
end
