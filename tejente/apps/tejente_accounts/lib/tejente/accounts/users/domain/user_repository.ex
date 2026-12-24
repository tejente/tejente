defmodule Tejente.Accounts.Users.Domain.UserRepository do
  @moduledoc "Port for the User aggregate."
  alias Tejente.Accounts.Shared.Domain.UserId
  alias Tejente.Accounts.Users.Domain.{Email, User}

  @doc """
  Returns `{:error, {:email_taken, email}}` when another user has the email. A new user is stored with its
  roles; saving an existing one leaves them as they are (`save_roles/1`), so a change of password or of
  anything else that loaded the user earlier does not bring back a revoked role nor drop a granted one.
  """
  @callback save(User.t()) :: :ok | {:error, term()}

  @doc """
  AUTH21: writes the roles of a user that exists. Only granting and revoking call it, with the account locked
  and the user loaded after the lock.
  """
  @callback save_roles(User.t()) :: :ok
  @callback search(UserId.t()) :: User.t() | nil

  @doc "OR15: removes the account with its sessions, API keys, and the codes and requests of its e-mail."
  @callback delete(User.t()) :: :ok
  @callback search_by_email(Email.t()) :: User.t() | nil
  @callback search_many([UserId.t()]) :: [User.t()]

  @doc "AH4: remembers when the account last opened a normal session. Not part of the aggregate."
  @callback record_login(UserId.t(), DateTime.t()) :: :ok

  @doc "AH4: `%{user_id => %{last_login_at, created_at}}` of the accounts that exist (`nil` = never)."
  @callback login_info([UserId.t()]) :: %{String.t() => map()}

  @doc "I18N1: remembers the language of an account (`nil` clears it). Not part of the aggregate."
  @callback set_locale(UserId.t(), String.t() | nil) :: :ok

  @doc "I18N1: the language an account chose, or `nil` (not chosen, or no such account)."
  @callback locale(UserId.t()) :: String.t() | nil
end
