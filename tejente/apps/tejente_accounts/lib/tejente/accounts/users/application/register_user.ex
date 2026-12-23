defmodule Tejente.Accounts.Users.Application.RegisterUser do
  @moduledoc "AUTH1: anybody may register (email + password); gets the configured default roles."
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
      deps.transaction.run(fn -> register(deps, id, email, hashed, roles) end)
    end
  end

  @doc """
  ON15: whether `run/2` would accept the values, without writing anything. `input`: `email` and, when a
  password will be chosen now, `password`.
  """
  @spec check(map()) :: :ok | {:error, term()}
  def check(input) do
    with {:ok, _email} <- Email.new(input[:email]),
         :ok <- password(input),
         do: :ok
  end

  defp password(%{password: password}) do
    with {:ok, _} <- Password.new(password), do: :ok
  end

  defp password(_input), do: :ok

  defp register(deps, id, email, hashed, roles) do
    if deps.repository.search_by_email(email) do
      {:error, {:email_taken, Email.value(email)}}
    else
      {user, events} = User.register(id, email, hashed, roles)
      # the unique index still guards concurrent registrations (save → :email_taken)
      Tejente.Shared.UseCase.save_and_publish(deps, user, events)
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.Users)
end
