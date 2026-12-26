defmodule Tejente.Accounts.Users.Infrastructure.Persistence.EctoUserRepository do
  @moduledoc "Ecto adapter of `UserRepository`."
  @behaviour Tejente.Accounts.Users.Domain.UserRepository

  import Ecto.Query, only: [from: 2]

  alias Tejente.Accounts.Shared.Infrastructure.Repo
  alias Tejente.Accounts.Users.Infrastructure.Persistence.UserSchema

  @impl true
  def save(user) do
    user
    |> UserSchema.changeset()
    |> Repo.insert(
      on_conflict:
        {:replace,
         [
           :email,
           :hashed_password,
           :must_change_password,
           :temporary_until,
           :password_changed_at,
           :updated_at
         ]},
      conflict_target: :id
    )
    |> case do
      {:ok, _} -> :ok
      {:error, %{errors: [email: _]}} -> {:error, {:email_taken, user.email.value}}
      {:error, reason} -> {:error, reason}
    end
  end

  @impl true
  def save_roles(user) do
    from(u in UserSchema, where: u.id == ^user.id.value)
    |> Repo.update_all(set: [roles: user.roles, updated_at: DateTime.utc_now()])

    :ok
  end

  @impl true
  def search(id), do: Repo.get(UserSchema, id.value) |> to_domain()

  @impl true
  def search_by_email(email), do: Repo.get_by(UserSchema, email: email.value) |> to_domain()

  @impl true
  def delete(user) do
    id = Ecto.UUID.dump!(user.id.value)

    # these have no reference to the user: a request leaves a row also when nobody has that e-mail
    Repo.query!("DELETE FROM accounts.login_codes WHERE user_id = $1 OR email = $2", [
      id,
      user.email.value
    ])

    for table <- ~w(email_codes password_recovery_requests),
        do: Repo.query!("DELETE FROM accounts.#{table} WHERE email = $1", [user.email.value])

    # sessions and API keys go with the row
    from(u in UserSchema, where: u.id == ^user.id.value) |> Repo.delete_all()
    :ok
  end

  @impl true
  def search_many(ids) do
    values = Enum.map(ids, & &1.value)

    from(u in UserSchema, where: u.id in ^values)
    |> Repo.all()
    |> Enum.map(&UserSchema.to_domain/1)
  end

  @impl true
  def record_login(id, at) do
    from(u in UserSchema, where: u.id == ^id.value) |> Repo.update_all(set: [last_login_at: at])
    :ok
  end

  @impl true
  def set_locale(id, locale) do
    from(u in UserSchema, where: u.id == ^id.value) |> Repo.update_all(set: [locale: locale])
    :ok
  end

  @impl true
  def locale(id) do
    from(u in UserSchema, where: u.id == ^id.value, select: u.locale) |> Repo.one()
  end

  @impl true
  def login_info(ids) do
    values = Enum.map(ids, & &1.value)

    from(u in UserSchema,
      where: u.id in ^values,
      select: {u.id, %{last_login_at: u.last_login_at, created_at: u.inserted_at}}
    )
    |> Repo.all()
    |> Map.new()
  end

  defp to_domain(nil), do: nil
  defp to_domain(row), do: UserSchema.to_domain(row)
end
