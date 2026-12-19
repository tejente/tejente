defmodule Tejente.Accounts.Users.Domain.SessionTokenRepository do
  @moduledoc "Port for login sessions (stored by token hash)."
  alias Tejente.Accounts.Users.Domain.SessionToken

  @callback insert(SessionToken.t()) :: :ok | {:error, term()}
  @doc "User id of a session of `context` created after `valid_since`, or nil."
  @callback user_id(token_hash :: binary(), context :: String.t(), valid_since :: DateTime.t()) ::
              String.t() | nil
  @callback delete(token_hash :: binary()) :: :ok

  @doc "The sessions of a user of `context` created after `valid_since`, newest first."
  @callback list(user_id :: String.t(), context :: String.t(), valid_since :: DateTime.t()) :: [
              SessionToken.t()
            ]

  @doc "Deletes one session of this user; `{:error, :not_found}` when it is not theirs or not there."
  @callback delete_for_user(user_id :: String.t(), token_hash :: binary()) ::
              :ok | {:error, :not_found}

  @doc "Deletes every session of the user of every context, except `except` (a hash) when given."
  @callback delete_all(user_id :: String.t(), except :: binary() | nil) :: :ok

  @doc "Deletes every session of the user of one `context` (a newer recovery link replaces the older)."
  @callback delete_context(user_id :: String.t(), context :: String.t()) :: :ok
end
