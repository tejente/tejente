defmodule TejenteWeb.SecretHeaders do
  @moduledoc """
  The headers of the public pickup of a one-time secret (OS15, ADR-103): nothing kept in a cache, no
  referrer, not indexed, not framed, and no script, style or request that is not this server's.
  """
  @behaviour Plug

  import Plug.Conn

  @csp "default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self'; font-src 'self'; " <>
         "connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    merge_resp_headers(conn, [
      {"cache-control", "no-store"},
      {"referrer-policy", "no-referrer"},
      {"x-robots-tag", "noindex, nofollow"},
      {"x-frame-options", "DENY"},
      {"x-content-type-options", "nosniff"},
      {"content-security-policy", @csp}
    ])
  end
end
