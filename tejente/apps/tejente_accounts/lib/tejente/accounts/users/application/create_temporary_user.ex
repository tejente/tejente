defmodule Tejente.Accounts.Users.Application.CreateTemporaryUser do
  @moduledoc """
  AUTH14: an admin creates an account with a temporary password. The use case makes the password (the web
  never does), returns it **once** and stores only its hash; the person must replace it before anything
  else (AUTH12) and it stops working after seven days. `input`: `actor`, `id`, `email`.

  The permission is `accounts.user.create_temporary`. Whether the actor may do it for a given network is
  the web's check (the membership flag), which then adds the person to the network.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.Shared.Domain.UserId
  alias Tejente.Accounts.Users.Application.{Permissions, Roles, Sessions}
  alias Tejente.Accounts.Users.Domain.{Email, Role, User}
  alias Tejente.Shared.Authorization

  @permission Permissions.fetch!("accounts.user.create_temporary")

  @impl true
  def run(input, deps \\ deps()) do
    with :ok <- Authorization.authorize(input[:actor], @permission),
         {:ok, id} <- UserId.new(input[:id]),
         {:ok, email} <- Email.new(input[:email]) do
      password = deps.password_generator.generate()
      # hashed outside the transaction: it is slow on purpose
      hashed = deps.password_hasher.hash(password)
      until = DateTime.add(deps.clock.utc_now(), Sessions.temporary_days(), :day)
      roles = Enum.map(Roles.default_roles(), &Role.new!/1)

      deps.transaction.run(fn ->
        create(deps, {id, email, hashed, roles, until}, input[:actor].id, password)
      end)
    end
  end

  defp create(deps, {id, email, hashed, roles, until}, by, password) do
    if deps.repository.search_by_email(email) do
      {:error, {:email_taken, Email.value(email)}}
    else
      {user, events} = User.create_temporary(id, email, hashed, roles, until, by)

      with :ok <- Tejente.Shared.UseCase.save_and_publish(deps, user, events) do
        {:ok, %{user_id: UserId.value(id), temporary_password: password, valid_until: until}}
      end
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.Users)
end
