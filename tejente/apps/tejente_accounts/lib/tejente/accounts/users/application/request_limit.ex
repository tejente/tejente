defmodule Tejente.Accounts.Users.Application.RequestLimit do
  @moduledoc """
  What the doors that send a secret by e-mail (the recovery link, PWR3, and the sign-in code, CL2) share:
  3 requests per e-mail and 10 per IP and hour, counted over a log that records **every** request, whether or
  not the e-mail has an account, so the counts say nothing about who has one. The IP is only a hash.
  """
  alias Tejente.Accounts.Shared.Domain.SixDigitCode

  @per_email 3
  @per_ip 10
  @window_seconds 3600

  @doc """
  Whether one more request is within the limits. `log` is a module with `count(field, value, since)`
  (`RecoveryRequestLog`, `LoginCodeRepository`).
  """
  @spec allowed?(module(), String.t(), String.t() | nil, DateTime.t()) :: boolean()
  def allowed?(log, key, ip_hash, now) do
    since = DateTime.add(now, -@window_seconds, :second)

    log.count(:email, key, since) < @per_email and
      (is_nil(ip_hash) or log.count(:ip_hash, ip_hash, since) < @per_ip)
  end

  @doc "The hash of the address a request came from (kept apart per `scope`), or nil when there is none."
  @spec ip_hash(String.t(), String.t() | nil) :: String.t() | nil
  def ip_hash(scope, ip) when is_binary(ip) and ip != "", do: SixDigitCode.ip_hash(scope, ip)
  def ip_hash(_scope, _ip), do: nil
end
