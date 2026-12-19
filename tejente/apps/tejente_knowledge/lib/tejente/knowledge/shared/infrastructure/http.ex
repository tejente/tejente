defmodule Tejente.Knowledge.Shared.Infrastructure.Http do
  @moduledoc """
  The one HTTP client of the core adapters (OpenRouter, the notice webhook): JSON in, status and
  body out, TLS verified against the system CA store, no redirects, a timeout. `:httpc`, so there
  is no dependency to add.
  """

  @spec post(String.t(), [{String.t(), String.t()}], iodata(), keyword()) ::
          {:ok, non_neg_integer(), binary()} | {:error, term()}
  def post(url, headers, body, opts \\ []) do
    timeout = Keyword.get(opts, :timeout, 15_000)
    headers = for {k, v} <- headers, do: {String.to_charlist(k), String.to_charlist(v)}

    request = {String.to_charlist(url), headers, ~c"application/json", IO.iodata_to_binary(body)}

    http_opts = [
      timeout: timeout,
      connect_timeout: min(timeout, 10_000),
      autoredirect: false,
      ssl: ssl()
    ]

    case :httpc.request(:post, request, http_opts, body_format: :binary) do
      {:ok, {{_, status, _}, _headers, response}} -> {:ok, status, response}
      {:error, reason} -> {:error, reason}
    end
  end

  defp ssl do
    [
      verify: :verify_peer,
      cacerts: :public_key.cacerts_get(),
      customize_hostname_check: [match_fun: :public_key.pkix_verify_hostname_match_fun(:https)]
    ]
  end
end
