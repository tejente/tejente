defmodule Tejente.Knowledge.Shared.Infrastructure.OpenRouter do
  @moduledoc """
  The HTTP side of the OpenRouter adapters (AD4, AD5): one POST with retries. Only providers that
  neither keep nor collect data, unless told otherwise (`zero_retention: false`). A rate limit (429)
  or a server error (5xx) is retried with a growing wait; anything else is refused at once. The
  error names the status and OpenRouter's message, never the key. `post_classified/5` also says what
  kind of failure it was (the system check, ON6).

  Every call is metered (ADR-048): the response's `usage` gives the tokens and the cost in credits
  (1 credit = 1 USD). The entry also carries the network and the member (and API key, if any) taken
  from the `Scope`'s caller. Recording never changes the answer: a failure is logged and emitted as
  telemetry.

  `config :tejente_knowledge, #{inspect(__MODULE__)}, api_key:, embedding_model:, llm_model:,
  zero_retention:, base_url:, usage_log:` (`post:` and `retry_delay:` are for tests; `usage_log:
  nil` turns metering off, as in tests).
  """
  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.Http

  require Logger

  @attempts 3
  @base_url "https://openrouter.ai/api/v1"

  def config, do: Application.get_env(:tejente_knowledge, __MODULE__, [])

  @type failure :: {:status, integer(), String.t()} | {:transport, term()}

  @spec post(
          Scope.t() | nil,
          String.t(),
          map(),
          pos_integer(),
          keyword()
        ) :: {:ok, map()} | {:error, String.t()}
  def post(scope, path, payload, timeout, opts \\ []) do
    case post_classified(scope, path, payload, timeout, opts) do
      {:ok, json} -> {:ok, json}
      {:error, message, _failure} -> {:error, message}
    end
  end

  @doc """
  `post/5` with the failure told apart: the status of the refusal, or the reason the request did not get an
  answer. `opts[:attempts]` limits the attempts (3 by default).
  """
  @spec post_classified(Scope.t() | nil, String.t(), map(), pos_integer(), keyword()) ::
          {:ok, map()} | {:error, String.t(), failure()}
  def post_classified(scope, path, payload, timeout, opts \\ []) do
    config = config()
    model = payload[:model] || config[:embedding_model]
    zdr? = Keyword.get(config, :zero_retention, true)

    payload =
      if zdr?,
        do: Map.put(payload, :provider, %{zdr: true, data_collection: "deny"}),
        else: payload

    body = JSON.encode!(payload)
    url = (config[:base_url] || @base_url) <> path
    key = to_string(config[:api_key])

    headers = [
      {"authorization", "Bearer " <> key},
      {"content-type", "application/json"}
    ]

    send =
      config[:post] ||
        fn url, headers, body -> Http.post(url, headers, body, timeout: timeout) end

    request = %{
      send: fn -> send.(url, headers, body) end,
      path: path,
      model: model,
      key: key,
      attempts: opts[:attempts] || @attempts,
      delay: config[:retry_delay] || 500
    }

    started = System.monotonic_time(:millisecond)
    result = attempt(1, request)
    latency = System.monotonic_time(:millisecond) - started

    case result do
      {:ok, json, attempts} ->
        record(scope, path, model, json, latency, attempts, opts)
        {:ok, json}

      {:error, message, failure, attempts} ->
        record_failure(scope, path, model, latency, attempts, message, opts)
        {:error, message, failure}
    end
  end

  defp attempt(n, request) do
    {outcome, retry?} =
      case request.send.() do
        {:ok, status, body} -> response(status, body)
        {:error, reason} -> {{:error, inspect(reason), {:transport, reason}}, true}
      end

    case outcome do
      {:ok, json} ->
        {:ok, json, n}

      {:error, message, failure} ->
        if retry? and n < request.attempts do
          Process.sleep(n * request.delay)
          attempt(n + 1, request)
        else
          message = "OpenRouter #{request.path} failed with model #{request.model}: #{message}"
          {:error, without_key(message, request.key), failure, n}
        end
    end
  end

  # a provider or a proxy may echo what it was sent
  defp without_key(message, ""), do: message
  defp without_key(message, key), do: String.replace(message, key, "[key]")

  # OpenRouter can report an upstream failure with status 200.
  defp response(status, body) do
    json = decode(body)

    if status in 200..299 and not Map.has_key?(json, "error") do
      {{:ok, json}, false}
    else
      said = get_in(json, ["error", "message"]) || ""
      message = String.trim("#{status} #{said}")
      failure = {:status, code(status, json), to_string(said)}
      {{:error, message, failure}, status == 429 or status >= 500}
    end
  end

  defp code(status, json) when status in 200..299 do
    case get_in(json, ["error", "code"]) do
      code when is_integer(code) -> code
      _ -> status
    end
  end

  defp code(status, _json), do: status

  defp decode(body) do
    case JSON.decode(body) do
      {:ok, %{} = json} -> json
      _ -> %{}
    end
  end

  # ── metering (ADR-048) ───────────────────────────────────────────────────────────────────

  defp record(scope, path, requested_model, json, latency, attempts, opts) do
    usage = json["usage"] || %{}
    caller = Scope.caller(scope)
    prompt = usage["prompt_tokens"] || usage["input_tokens"] || 0
    completion = usage["completion_tokens"] || usage["output_tokens"] || 0

    write(scope, %{
      at: now(),
      actor_id: caller[:actor],
      api_key_id: caller[:api_key_id],
      api_key_name: caller[:api_key_name],
      document_id: caller[:document_id],
      document_version: caller[:document_version],
      job_id: caller[:job_id],
      area: caller[:area],
      kind: kind(path),
      operation: operation(opts, path),
      model: json["model"] || requested_model,
      prompt_tokens: prompt,
      completion_tokens: completion,
      total_tokens: total(usage, prompt, completion),
      cached_tokens: cached(usage),
      cost: cost(usage["cost"]),
      cost_source: cost_source(usage["cost"]),
      is_byok: usage["is_byok"] == true,
      latency_ms: latency,
      status: "ok",
      openrouter_id: json["id"],
      meta: meta(usage, opts, attempts)
    })
  end

  defp record_failure(scope, path, requested_model, latency, attempts, message, opts) do
    caller = Scope.caller(scope)

    write(scope, %{
      at: now(),
      actor_id: caller[:actor],
      api_key_id: caller[:api_key_id],
      api_key_name: caller[:api_key_name],
      document_id: caller[:document_id],
      document_version: caller[:document_version],
      job_id: caller[:job_id],
      area: caller[:area],
      kind: kind(path),
      operation: operation(opts, path),
      model: requested_model,
      cost: Decimal.new(0),
      cost_source: "none",
      latency_ms: latency,
      status: "error",
      error: String.slice(to_string(message), 0, 500),
      meta: meta(%{}, opts, attempts)
    })
  end

  defp write(scope, entry) do
    case config()[:usage_log] do
      nil ->
        :ok

      module ->
        try do
          module.record(scope, entry)
        rescue
          error ->
            warn(Exception.message(error))
        catch
          kind, reason ->
            warn(inspect({kind, reason}))
        end
    end

    :ok
  end

  defp warn(reason) do
    Logger.warning("AI usage was not recorded: #{reason}")

    :telemetry.execute(
      [:knowledge, :ai_usage, :record_error],
      %{count: 1},
      %{reason: reason}
    )

    :ok
  end

  defp now, do: DateTime.utc_now() |> DateTime.truncate(:millisecond)
  defp operation(opts, path), do: opts[:operation] || kind(path)
  defp total(%{"total_tokens" => total}, _prompt, _completion) when is_integer(total), do: total
  defp total(_usage, prompt, completion), do: prompt + completion
  defp cached(usage), do: get_in(usage, ["prompt_tokens_details", "cached_tokens"]) || 0
  defp cost_source(value) when is_number(value), do: "provider"
  defp cost_source(_value), do: "none"

  defp kind("/embeddings"), do: "embedding"
  defp kind("/decisions"), do: "decision"
  defp kind(_path), do: "chat"

  defp cost(value) when is_integer(value), do: Decimal.new(value)

  defp cost(value) when is_float(value),
    do: value |> Decimal.from_float() |> Decimal.round(10)

  defp cost(_value), do: Decimal.new(0)

  defp meta(usage, opts, attempts) do
    %{
      "attempts" => attempts,
      "items" => opts[:items],
      "cost_details" => usage["cost_details"]
    }
    |> Enum.reject(fn {_key, value} -> is_nil(value) end)
    |> Map.new()
  end
end
