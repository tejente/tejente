defmodule Tejente.Accounts.Users.Application.ChangePassword do
  @moduledoc """
  AUTH13: a person changes their own password with the current one. Their current session stays; the
  others close unless `close_others` is false (it is true by default); their agents (keys, connections)
  keep working. `input`: `actor`, `current_password`, `new_password`, `session_token` (the one they hold).

  A wrong current password is `:invalid_credentials` and says nothing about which part failed.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.Shared.Domain.UserId
  alias Tejente.Accounts.Users.Application.Sessions
  alias Tejente.Accounts.Users.Domain.{Password, User}
  alias Tejente.Shared.Actor

  @impl true
  def run(input, deps \\ deps()) do
    with %Actor{kind: :user, id: user_id} <- input[:actor] || {:error, {:forbidden, :user}},
         {:ok, current} <- current(input[:current_password]),
         %User{} = user <-
           deps.repository.search(UserId.new!(user_id)) || {:error, :invalid_credentials},
         true <- deps.password_hasher.verify(Password.value(current), user.hashed_password),
         {:ok, new} <- Password.new(input[:new_password]) do
      hashed = deps.password_hasher.hash(Password.value(new))

      keep =
        if Map.get(input, :close_others, true), do: {:close, Sessions.hash(input[:session_token])}

      deps.transaction.run(fn -> change(deps, user, hashed, keep) end)
    else
      %Actor{} -> {:error, {:forbidden, :user}}
      false -> {:error, :invalid_credentials}
      {:error, _} = error -> error
      _ -> {:error, {:forbidden, :user}}
    end
  end

  defp current(raw) do
    case Password.new(raw) do
      {:ok, password} -> {:ok, password}
      {:error, _} -> {:error, :invalid_credentials}
    end
  end

  defp change(deps, user, hashed, keep) do
    {changed, events} = User.change_password(user, hashed, false, deps.clock.utc_now())

    with :ok <- Tejente.Shared.UseCase.save_and_publish(deps, changed, events) do
      case keep do
        {:close, hash} -> deps.session_tokens.delete_all(UserId.value(user.id), hash)
        nil -> :ok
      end
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.Users)
end
