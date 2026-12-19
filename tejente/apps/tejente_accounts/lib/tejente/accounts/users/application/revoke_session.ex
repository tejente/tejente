defmodule Tejente.Accounts.Users.Application.RevokeSession do
  @moduledoc """
  AUTH16: a person closes one of their own sessions by its id. Anything that is not theirs is
  `{:error, :not_found}`, the same as one that does not exist. `input`: `actor`, `id`.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.Users.Domain.SessionToken
  alias Tejente.Shared.Actor

  @impl true
  def run(input, deps \\ deps()) do
    with %Actor{kind: :user, id: user_id} <- input[:actor],
         {:ok, hash} <- SessionToken.hash_of_id(input[:id]) do
      deps.session_tokens.delete_for_user(user_id, hash)
    else
      %Actor{} -> {:error, {:forbidden, :user}}
      nil -> {:error, {:forbidden, :user}}
      :error -> {:error, :not_found}
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.Users)
end
