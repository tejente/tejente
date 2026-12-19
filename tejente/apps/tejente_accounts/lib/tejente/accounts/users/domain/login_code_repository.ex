defmodule Tejente.Accounts.Users.Domain.LoginCodeRepository do
  @moduledoc """
  Port: the sign-in codes (CL2-CL4). Every request is stored, with or without account (`user_id` nil: it can
  never be claimed), so the counts of the limits tell nothing about who has an account. It only stores; the
  limits and the rules are the policy of `RequestLoginCode` and `VerifyLoginCode`.
  """

  @type code :: %{
          id: String.t(),
          email: String.t(),
          user_id: String.t() | nil,
          salt: binary(),
          code_hash: binary(),
          ip_hash: String.t() | nil,
          expires_at: DateTime.t(),
          inserted_at: DateTime.t(),
          attempts: non_neg_integer()
        }

  @doc "A fresh id for a request (what the page carries to say which code is being typed)."
  @callback next_id() :: String.t()

  @callback insert(map()) :: :ok

  @doc "How many codes were asked for this `email` or from this `ip_hash` after `since`."
  @callback count(field :: :email | :ip_hash, value :: String.t(), since :: DateTime.t()) ::
              non_neg_integer()

  @doc """
  Takes one attempt from a code that can still be tried: of a person, not used, not expired, fewer than `max`
  attempts. Atomic, so concurrent guesses cannot exceed the limit. `:error` when it cannot be tried.
  """
  @callback claim_attempt(id :: String.t(), now :: DateTime.t(), max :: pos_integer()) ::
              {:ok, code()} | :error

  @doc "Marks the code as used, once: `:error` when it already was (atomic, so one of two uses wins)."
  @callback mark_used(id :: String.t(), now :: DateTime.t()) :: :ok | :error
end
