defmodule Tejente.Accounts.Users.Application.ListSessions do
  @moduledoc """
  AUTH16: the open sessions of the person, newest first, with their browser, and the one they are using
  marked. The restricted session of a forced change is not a session and is not listed. `input`: `actor`,
  `session_token` (the one they hold). The id of a session is not its token: it only names it to close it.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.Users.Application.Sessions
  alias Tejente.Accounts.Users.Domain.SessionToken
  alias Tejente.Shared.Actor

  @impl true
  def run(input, deps \\ deps()) do
    case input[:actor] do
      %Actor{kind: :user, id: user_id} ->
        mine = Sessions.hash(input[:session_token])
        since = Sessions.session_since(deps.clock.utc_now())

        {:ok,
         for session <- deps.session_tokens.list(user_id, Sessions.session(), since) do
           %{
             id: SessionToken.id(session),
             inserted_at: session.inserted_at,
             user_agent: session.user_agent,
             current: session.token_hash == mine
           }
         end}

      _ ->
        {:error, {:forbidden, :user}}
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.Users)
end
