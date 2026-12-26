defmodule Tejente.Accounts.Users.Domain.EmailCodeRepository do
  @moduledoc """
  Port: the codes that confirm the e-mail of an account that does not exist yet (ON38). Apart from the
  sign-in codes (`LoginCodeRepository`): neither serves for the other. It only stores; the limits and the
  rules are the policy of `RequestEmailCode` and `VerifyEmailCode`.
  """

  @type code :: %{
          id: String.t(),
          email: String.t(),
          salt: binary(),
          code_hash: binary(),
          ip_hash: String.t() | nil,
          expires_at: DateTime.t(),
          inserted_at: DateTime.t(),
          attempts: non_neg_integer()
        }

  @callback next_id() :: String.t()

  @callback insert(map()) :: :ok

  @doc "How many codes were asked for this `email` or from this `ip_hash` after `since`."
  @callback count(field :: :email | :ip_hash, value :: String.t(), since :: DateTime.t()) ::
              non_neg_integer()

  @doc """
  Takes one attempt from a code that can still be tried: not used, not expired, fewer than `max` attempts.
  Atomic, so concurrent guesses cannot exceed the limit. `:error` when it cannot be tried.
  """
  @callback claim_attempt(id :: String.t(), now :: DateTime.t(), max :: pos_integer()) ::
              {:ok, code()} | :error

  @doc "Marks the code as used, once: `:error` when it already was (atomic, so one of two uses wins)."
  @callback mark_used(id :: String.t(), now :: DateTime.t()) :: :ok | :error
end
