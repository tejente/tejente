defmodule Tejente.Accounts.Users.Application.RegisterUser do
  @moduledoc """
  AUTH1: anybody may register (email + password); gets the configured default roles. `input`: `id`, `email`,
  `password` and, when a person accepted the legal texts to create it, `acceptance` (what they were shown): the
  account and its acceptance are stored together or not at all (LT12).
  """
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.Shared.Domain.UserId
  alias Tejente.Accounts.Users.Application.Roles
  alias Tejente.Accounts.Users.Domain.{Email, Password, Role, User}

  @impl true
  def run(input, deps \\ deps()) do
    with {:ok, id} <- UserId.new(input[:id]),
         {:ok, email} <- Email.new(input[:email]),
         {:ok, password} <- Password.new(input[:password]) do
      # hash outside the transaction: it is slow on purpose
      hashed = deps.password_hasher.hash(Password.value(password))
      roles = Enum.map(Roles.default_roles(), &Role.new!/1)

      deps.transaction.run(fn -> create(deps, {id, email, hashed, roles}, input[:acceptance]) end)
    end
  end

  @doc """
  ON15: whether `run/2` would accept the values, without writing anything. `input`: `email` and, when a
  password will be chosen now, `password`.
  """
  @spec check(map()) :: :ok | {:error, term()}
  def check(input) do
    with {:ok, _email} <- Email.new(input[:email]), do: password(input)
  end

  defp password(%{password: password}) do
    with {:ok, _} <- Password.new(password), do: :ok
  end

  defp password(_input), do: :ok

  # LT12: in the same transaction, the account and what it accepted
  defp create(deps, {id, email, hashed, roles}, accepted) do
    with :ok <- register(deps, id, email, hashed, roles),
         do: accept(deps, UserId.value(id), accepted)
  end

  defp register(deps, id, email, hashed, roles) do
    if deps.repository.search_by_email(email) do
      {:error, {:email_taken, Email.value(email)}}
    else
      {user, events} = User.register(id, email, hashed, roles)
      # the unique index still guards concurrent registrations (save → :email_taken)
      Tejente.Shared.UseCase.save_and_publish(deps, user, events)
    end
  end

  defp accept(_deps, _user_id, nil), do: :ok

  defp accept(deps, user_id, shown),
    do: deps.acceptances.record(user_id, shown, deps.clock.utc_now())

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.Users)
end
