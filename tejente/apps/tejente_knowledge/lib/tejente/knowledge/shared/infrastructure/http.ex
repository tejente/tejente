defmodule Tejente.Knowledge.Shared.Infrastructure.Http do
  @moduledoc """
  The one HTTP client of the core adapters (OpenRouter, the notice webhook): JSON in and out, the status and
  the body back, TLS verified against the system CA store, no redirects, a timeout. `:httpc`, so there
  is no dependency to add.
  """

  @spec post(String.t(), [{String.t(), String.t()}], iodata(), keyword()) ::
          {:ok, non_neg_integer(), binary()} | {:error, term()}
  def post(url, headers, body, opts \\ []) do
    headers = for {k, v} <- headers, do: {String.to_charlist(k), String.to_charlist(v)}

    request(
      :post,
      {String.to_charlist(url), headers, ~c"application/json", IO.iodata_to_binary(body)},
      opts
    )
  end

  @spec get(String.t(), [{String.t(), String.t()}], keyword()) ::
          {:ok, non_neg_integer(), binary()} | {:error, term()}
  def get(url, headers, opts \\ []) do
    headers = for {k, v} <- headers, do: {String.to_charlist(k), String.to_charlist(v)}
    request(:get, {String.to_charlist(url), headers}, opts)
  end

  defp request(method, request, opts) do
    timeout = Keyword.get(opts, :timeout, 15_000)

    http_opts = [
      timeout: timeout,
      connect_timeout: min(timeout, 10_000),
      autoredirect: false,
      ssl: ssl_options()
    ]

    case :httpc.request(method, request, http_opts, body_format: :binary) do
      {:ok, {{_, status, _}, _headers, response}} -> {:ok, status, response}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc "The TLS options of every request of the core: the server's certificate verified against the system."
  @spec ssl_options() :: keyword()
  def ssl_options do
    [
      verify: :verify_peer,
      cacerts: :public_key.cacerts_get(),
      customize_hostname_check: [match_fun: :public_key.pkix_verify_hostname_match_fun(:https)]
    ]
  end
end
