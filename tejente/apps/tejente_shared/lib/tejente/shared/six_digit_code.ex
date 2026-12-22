defmodule Tejente.Shared.SixDigitCode do
  @moduledoc """
  The six-digit secret of the e-mail doors (the PIN of OAuth, OA2, the sign-in code, CL3, and the PIN of a
  one-time secret, OS7): random, never stored in clear. Pure.

  Six digits are a million combinations, safe only together with the rest: the code lives 10 minutes, allows
  5 attempts and one use, and asking for it is rate limited. It is hashed with PBKDF2 and a per-code salt, so
  a leaked table is not a list of codes.
  """
  @digits 6
  @ttl_seconds 600
  @max_attempts 5
  @iterations 50_000

  def digits, do: @digits
  def ttl_seconds, do: @ttl_seconds
  def max_attempts, do: @max_attempts

  @doc "A new code: `{code, salt, hash}`."
  @spec generate() :: {String.t(), binary(), binary()}
  def generate do
    code =
      :crypto.strong_rand_bytes(8)
      |> :binary.decode_unsigned()
      |> rem(10 ** @digits)
      |> Integer.to_string()
      |> String.pad_leading(@digits, "0")

    salt = :crypto.strong_rand_bytes(16)
    {code, salt, hash(code, salt)}
  end

  @spec hash(String.t(), binary()) :: binary()
  def hash(code, salt), do: :crypto.pbkdf2_hmac(:sha256, code, salt, @iterations, 32)

  @doc "Whether `given` is the code (constant time). Anything that is not six digits is not."
  @spec valid?(term(), binary(), binary()) :: boolean()
  def valid?(given, salt, expected_hash) when is_binary(given) do
    code = String.trim(given)
    Regex.match?(~r/^\d{6}$/, code) and :crypto.hash_equals(hash(code, salt), expected_hash)
  end

  def valid?(_given, _salt, _hash), do: false

  @doc "The hash of an address of the network, to rate limit by IP without keeping the IP. `scope` keeps each door's hashes apart."
  @spec ip_hash(String.t(), String.t() | nil) :: String.t() | nil
  def ip_hash(scope, ip) when is_binary(ip),
    do: :crypto.hash(:sha256, scope <> "-ip:" <> ip) |> Base.encode16(case: :lower)

  def ip_hash(_scope, _ip), do: nil
end
