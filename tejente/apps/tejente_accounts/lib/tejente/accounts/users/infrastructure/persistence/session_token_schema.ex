defmodule Tejente.Accounts.Users.Infrastructure.Persistence.SessionTokenSchema do
  @moduledoc false
  use Ecto.Schema

  @schema_prefix "accounts"
  @primary_key {:token_hash, :binary, autogenerate: false}
  schema "session_tokens" do
    field :user_id, Ecto.UUID
    field :context, :string
    field :user_agent, :string
    field :inserted_at, :utc_datetime_usec
  end
end
