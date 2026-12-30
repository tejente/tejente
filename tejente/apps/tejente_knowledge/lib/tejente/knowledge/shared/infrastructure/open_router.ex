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

  A network may pay with its own key (AIK3): `network_key` is asked on every call that has a network. When that
  key fails, cannot be read or is missing where the instance demands one, the call fails with `:network_ai_key` or
  `:network_ai_key_missing`: the key of the instance is never used in its place, since the instance would pay
  without knowing (AIK4, AIK6). Only a 401, 402 or 403 is a failure of the key; `network_key_result` keeps it and
  forgets it with the next good call.

  A network with an AI credit is paid with the key of the instance while it has credit left and the instance is
  under its monthly cap (AIK7): both are read once per call, before the first attempt and out of any transaction.
  With either reached, or unreadable, the call is neither sent nor metered and fails with `:ai_credit_exhausted`,
  `:instance_ai_credit_exhausted` or `:ai_credit_unavailable` (AIK9).

  `config :tejente_knowledge, #{inspect(__MODULE__)}, api_key:, embedding_model:, llm_model:,
  zero_retention:, base_url:, usage_log:, network_key:, network_key_result:` (`post:`, `get:`, `retry_delay:`
  and `clock:`, a function with the time now, are for tests; `usage_log: nil` turns metering off, as in tests, and
  then no credit can be read). `network_key: {m, f}` takes the network and answers `:none`, `:required`,
  `{:credit, %{credit_usd:, granted_at:, monthly_cap_usd:}}`, `{:ready, %{secret: fun, revision:, failing?:}}` or
  `{:unreadable, revision}`; `network_key_result: {m, f}` takes the network, the revision and `:ok` or
  `{:failed, reason}`.
  """
  alias Tejente.Knowledge.Shared.Domain.{AiCredit, AiStopped, Scope}
  alias Tejente.Knowledge.Shared.Infrastructure.Http
  alias Tejente.Shared.ReadGroup

  require Logger

  @attempts 3
  @base_url "https://openrouter.ai/api/v1"

  def config, do: Application.get_env(:tejente_knowledge, __MODULE__, [])

  @type failure ::
          {:status, integer(), String.t()}
          | {:moderated, String.t()}
          | {:transport, term()}
          | {:network_key, :rejected_key | :no_credit | :refused | :unavailable | :missing}
          | {:ai_credit, :exhausted | :instance_exhausted | :unavailable}

  @spec post(
          Scope.t() | nil,
          String.t(),
          map(),
          pos_integer(),
          keyword()
        ) ::
          {:ok, map()} | {:error, String.t() | AiStopped.code()}
  def post(scope, path, payload, timeout, opts \\ []) do
    case post_classified(scope, path, payload, timeout, opts) do
      {:ok, json} -> {:ok, json}
      {:error, _message, {:network_key, :missing}} -> {:error, :network_ai_key_missing}
      {:error, _message, {:network_key, _reason}} -> {:error, :network_ai_key}
      {:error, _message, {:ai_credit, reason}} -> {:error, credit_code(reason)}
      {:error, message, _failure} -> {:error, message}
    end
  end

  defp credit_code(:exhausted), do: :ai_credit_exhausted
  defp credit_code(:instance_exhausted), do: :instance_ai_credit_exhausted
  defp credit_code(:unavailable), do: :ai_credit_unavailable

  @doc """
  What OpenRouter says of a key (`GET /key`), which costs nothing: `{:ok, data}`. `secret` is a function, so
  that nothing prints the key.
  """
  @spec describe_key((-> String.t()), pos_integer()) :: {:ok, map()} | {:error, failure()}
  def describe_key(secret, timeout) do
    ReadGroup.external!("OpenRouter (the model, the embedder or the judge)")

    config = config()
    get = config[:get] || fn url, headers -> Http.get(url, headers, timeout: timeout) end

    answer =
      case get.((config[:base_url] || @base_url) <> "/key", headers(secret.())) do
        {:ok, status, body} -> response(status, body)
        {:error, reason} -> {{:error, "", {:transport, reason}}, false}
      end

    case answer do
      {{:ok, %{"data" => %{} = data}}, _} -> {:ok, data}
      {{:ok, _}, _} -> {:error, {:status, 200, ""}}
      {{:error, _message, failure}, _} -> {:error, failure}
    end
  end

  @doc """
  `post/5` with the failure told apart: the status of the refusal, or the reason the request did not get an
  answer. `opts[:attempts]` limits the attempts (3 by default); `opts[:key]` is a function with a key of the
  network of `scope` that is being tested: it is used as it is, and how it goes is not kept.
  """
  @spec post_classified(Scope.t() | nil, String.t(), map(), pos_integer(), keyword()) ::
          {:ok, map()} | {:error, String.t(), failure()}
  def post_classified(scope, path, payload, timeout, opts \\ []) do
    ReadGroup.external!("OpenRouter (the model, the embedder or the judge)")

    config = config()
    model = payload[:model] || config[:embedding_model]

    case paying_key(scope, config, opts) do
      {:ok, paid} ->
        call(scope, path, model, payload, timeout, paid, opts)

      # nothing was asked: there is no call to meter
      :missing ->
        {:error, "The network has to set its own OpenRouter key", {:network_key, :missing}}

      # AIK9: nothing is sent, so there is no call to meter either
      {:ai_credit, reason} ->
        {:error, "The AI credit does not allow the call", {:ai_credit, reason}}

      :unavailable ->
        message = "The OpenRouter key of the network cannot be read"
        opts = Keyword.put(opts, :key_source, "network")
        record_failure(scope, path, model, 0, 0, message, opts)
        {:error, message, {:network_key, :unavailable}}
    end
  end

  # ── which key pays (AIK3) ────────────────────────────────────────────────────────────────

  defp paying_key(scope, config, opts) do
    cond do
      opts[:key] -> {:ok, %{key: opts[:key].(), source: "network", report: nil, credit?: false}}
      is_nil(scope) or scope.network_id == "_instance" -> instance_key(config)
      is_nil(config[:network_key]) -> instance_key(config)
      true -> network_key(scope, config)
    end
  end

  defp instance_key(config, credit? \\ false) do
    {:ok, %{key: to_string(config[:api_key]), source: "instance", report: nil, credit?: credit?}}
  end

  defp network_key(%{network_id: network} = scope, config) do
    {module, function} = config[:network_key]

    case apply(module, function, [network]) do
      :none ->
        instance_key(config)

      :required ->
        :missing

      {:credit, credit} ->
        with_credit(scope, credit, config)

      {:unreadable, _revision} ->
        :unavailable

      {:ready, own} ->
        report = {network, own.revision, own.failing?}
        {:ok, %{key: own.secret.(), source: "network", report: report, credit?: false}}
    end
  rescue
    # not knowing whether it has one is not having none
    error ->
      Logger.warning(
        "the OpenRouter key of a network was not loaded: #{inspect(error.__struct__)}"
      )

      :unavailable
  end

  # AIK9: the spend of the network first, then the month of the instance. Calls at once may go a little over either.
  defp with_credit(scope, credit, config) do
    since = AiCredit.since(credit.granted_at)
    month = AiCredit.month(now())
    log = config[:usage_log]

    cond do
      AiCredit.reached?(log.credit_spent(scope, since), credit.credit_usd) ->
        {:ai_credit, :exhausted}

      AiCredit.reached?(log.month_spent(scope, month), credit.monthly_cap_usd) ->
        instance_exhausted()

      true ->
        instance_key(config, true)
    end
  rescue
    error -> unread(error.__struct__)
  catch
    kind, _ -> unread(kind)
  end

  defp instance_exhausted, do: {:ai_credit, :instance_exhausted}

  # not knowing what was spent is not having credit left
  defp unread(what) do
    Logger.warning("the spend of an AI credit was not read: #{inspect(what)}")
    {:ai_credit, :unavailable}
  end

  defp settle(%{source: "instance"}, result), do: result
  defp settle(%{report: nil}, result), do: result

  defp settle(%{report: {network, revision, failing?}}, {:ok, _, _} = result) do
    if failing?, do: report(network, revision, :ok)
    result
  end

  defp settle(%{report: {network, revision, _}}, {:error, message, failure, attempts} = result) do
    case key_failure(failure) do
      nil ->
        result

      reason ->
        report(network, revision, {:failed, reason})
        {:error, message, {:network_key, reason}, attempts}
    end
  end

  defp key_failure({:status, 401, _}), do: :rejected_key
  defp key_failure({:status, 402, _}), do: :no_credit
  defp key_failure({:status, 403, _}), do: :refused
  defp key_failure(_failure), do: nil

  # keeping it never changes the answer
  defp report(network, revision, result) do
    with {module, function} <- config()[:network_key_result],
         do: apply(module, function, [network, revision, result])

    :ok
  rescue
    error ->
      Logger.warning(
        "how the OpenRouter key of a network went was not recorded: #{inspect(error.__struct__)}"
      )
  end

  defp headers(key),
    do: [{"authorization", "Bearer " <> key}, {"content-type", "application/json"}]

  defp call(scope, path, model, payload, timeout, paid, opts) do
    config = config()
    opts = opts |> Keyword.put(:key_source, paid.source) |> Keyword.put(:ai_credit, paid.credit?)
    zdr? = Keyword.get(config, :zero_retention, true)

    payload =
      if zdr?,
        do: Map.put(payload, :provider, %{zdr: true, data_collection: "deny"}),
        else: payload

    body = JSON.encode!(payload)
    url = (config[:base_url] || @base_url) <> path
    headers = headers(paid.key)

    send =
      config[:post] ||
        fn url, headers, body -> Http.post(url, headers, body, timeout: timeout) end

    request = %{
      send: fn -> send.(url, headers, body) end,
      path: path,
      model: model,
      key: paid.key,
      attempts: opts[:attempts] || @attempts,
      delay: config[:retry_delay] || 500
    }

    started = System.monotonic_time(:millisecond)
    result = settle(paid, attempt(1, request))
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
      failure = failure(code(status, json), to_string(said), json)
      {{:error, message, failure}, status == 429 or status >= 500}
    end
  end

  # a 403 is also how OpenRouter refuses a text its moderation flagged: nothing is wrong with the key
  defp failure(403, said, %{"error" => %{"metadata" => %{"reasons" => _}}}),
    do: {:moderated, said}

  defp failure(status, said, _json), do: {:status, status, said}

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
      key_source: opts[:key_source],
      ai_credit: opts[:ai_credit] == true,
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
      key_source: opts[:key_source],
      ai_credit: opts[:ai_credit] == true,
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

  defp now do
    clock = config()[:clock] || (&DateTime.utc_now/0)
    DateTime.truncate(clock.(), :millisecond)
  end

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
