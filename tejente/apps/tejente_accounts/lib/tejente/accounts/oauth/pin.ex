defmodule Tejente.Accounts.OAuth.Pin do
  @moduledoc """
  The PIN of the e-mail door (OA2): six digits, random, never stored in clear. Pure. It is the six-digit
  secret every e-mail door shares (`Tejente.Accounts.Shared.Domain.SixDigitCode`: 10 minutes, 5 attempts, one use,
  PBKDF2 with a per-PIN salt); this module only names it for the OAuth door.
  """
  alias Tejente.Accounts.Shared.Domain.SixDigitCode

  defdelegate digits, to: SixDigitCode
  defdelegate ttl_seconds, to: SixDigitCode
  defdelegate max_attempts, to: SixDigitCode

  @doc "A new PIN: `{pin, salt, hash}`."
  @spec generate() :: {String.t(), binary(), binary()}
  defdelegate generate, to: SixDigitCode

  @spec hash(String.t(), binary()) :: binary()
  defdelegate hash(pin, salt), to: SixDigitCode

  @doc "Whether `given` is the PIN (constant time). Anything that is not six digits is not."
  @spec valid?(term(), binary(), binary()) :: boolean()
  defdelegate valid?(given, salt, expected_hash), to: SixDigitCode

  @doc "The hash of an address of the network, to rate limit by IP without keeping the IP."
  @spec ip_hash(String.t() | nil) :: String.t() | nil
  def ip_hash(nil), do: nil
  def ip_hash(ip), do: SixDigitCode.ip_hash("oauth", ip)
end
