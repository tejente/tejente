defmodule Tejente.Accounts.Users.Application.RevokeOtherSessions do
  @moduledoc """
  AUTH16: a person closes every session of theirs but the one they are using. `input`: `actor`,
  `session_token`.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.Users.Application.Sessions
  alias Tejente.Shared.Actor

  @impl true
  def run(input, deps \\ deps()) do
    case input[:actor] do
      %Actor{kind: :user, id: user_id} ->
        deps.session_tokens.delete_all(user_id, Sessions.hash(input[:session_token]))

      _ ->
        {:error, {:forbidden, :user}}
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.Users)
end
