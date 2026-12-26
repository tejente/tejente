defmodule Tejente.Accounts.Shared.Domain.SixDigitCode do
  @moduledoc """
  The six-digit secret of the e-mail doors of accounts (the PIN of OAuth, OA2, and the sign-in code, CL3). It
  lives in the shared kernel (`Tejente.Shared.SixDigitCode`), since one-time secrets use it too (ADR-103).
  """
  alias Tejente.Shared.SixDigitCode

  defdelegate digits, to: SixDigitCode
  defdelegate ttl_seconds, to: SixDigitCode
  defdelegate max_attempts, to: SixDigitCode
  defdelegate generate, to: SixDigitCode
  defdelegate hash(code, salt), to: SixDigitCode
  defdelegate valid?(given, salt, expected_hash), to: SixDigitCode
  defdelegate ip_hash(scope, ip), to: SixDigitCode
end
