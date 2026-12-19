defmodule Tejente.Accounts.Users.Infrastructure.Persistence.UserSchema do
  @moduledoc false
  use Ecto.Schema
  import Ecto.Changeset

  alias Tejente.Accounts.Users.Domain.User

  @schema_prefix "accounts"
  @primary_key {:id, Ecto.UUID, autogenerate: false}
  schema "users" do
    field :email, :string
    field :hashed_password, :string, redact: true
    field :roles, {:array, :string}, default: []
    field :must_change_password, :boolean, default: false
    field :temporary_until, :utc_datetime_usec
    field :password_changed_at, :utc_datetime_usec
    field :last_login_at, :utc_datetime_usec
    field :locale, :string
    timestamps(type: :utc_datetime_usec)
  end

  def changeset(%User{} = user) do
    %__MODULE__{}
    |> change(User.to_primitives(user))
    |> unique_constraint(:email, name: :users_email_index)
  end

  def to_domain(%__MODULE__{} = row),
    do:
      User.restore(
        Map.take(row, [
          :id,
          :email,
          :hashed_password,
          :roles,
          :must_change_password,
          :temporary_until,
          :password_changed_at
        ])
      )
end
