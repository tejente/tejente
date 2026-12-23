defmodule Tejente.Knowledge.ProbeAiTest do
  # ON5, ON6, ON8: one minimal call per model, classified, without retries, metered as the instance's and
  # without the key in any answer or log.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias Tejente.Knowledge.Shared.Application.ProbeAi
  alias Tejente.Knowledge.Shared.Infrastructure.{EctoAiUsageLog, NoAiProbe, OpenRouter}
  alias Tejente.Knowledge.Shared.Infrastructure.{OpenRouterProbe, Sql}
  alias Tejente.Knowledge.Test.Postgres

  @moduletag :postgres

  @key "sk-or-v1-secret-of-the-test"

  setup_all do: Postgres.real_connections()

  setup do
    Postgres.empty!()
    previous = Application.get_env(:tejente_knowledge, OpenRouter)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:tejente_knowledge, OpenRouter, previous),
        else: Application.delete_env(:tejente_knowledge, OpenRouter)
    end)

    :ok
  end

  # `answer.(path, payload)` is what OpenRouter answers; the test hears of every request.
  defp configure(answer, extra \\ []) do
    test = self()

    post = fn url, _headers, body ->
      path = URI.parse(url).path
      send(test, {:request, path, JSON.decode!(body)})
      answer.(path, JSON.decode!(body))
    end

    Application.put_env(
      :tejente_knowledge,
      OpenRouter,
      Keyword.merge(
        [
          api_key: @key,
          llm_model: "a/chat",
          embedding_model: "a/embed",
          usage_log: EctoAiUsageLog,
          post: post
        ],
        extra
      )
    )
  end

  defp size, do: Application.fetch_env!(:tejente_knowledge, :embedding_dimensions)

  defp ok("/api/v1/embeddings", _), do: embeddings([%{index: 0, embedding: vector(size())}])

  defp ok(_, _),
    do: {:ok, 200, JSON.encode!(%{choices: [%{message: %{content: "OK"}}]})}

  defp embeddings(data), do: {:ok, 200, JSON.encode!(%{data: data})}
  defp vector(length), do: List.duplicate(1.0, length)

  defp status(code, message),
    do: fn _, _ -> {:ok, code, JSON.encode!(%{error: %{message: message}})} end

  defp probe, do: ProbeAi.run(%{ai: OpenRouterProbe})

  defp rows do
    Sql.instance_rows(
      "SELECT network_id, operation, status, coalesce(error, '') FROM knowledge.ai_usage_log " <>
        "WHERE $1::text IS NOT NULL ORDER BY at, kind",
      ["x"]
    )
  end

  test "ON5 both models answering is correct: one call each, metered as the instance's" do
    configure(&ok/2)

    assert probe() == %{llm: :ok, embedding: :ok}
    assert_received {:request, "/api/v1/chat/completions", %{"model" => "a/chat"}}
    assert_received {:request, "/api/v1/embeddings", %{"model" => "a/embed", "input" => [_]}}
    refute_received {:request, _, _}

    assert [[nil, "system_check", "ok", ""], [nil, "system_check", "ok", ""]] = rows()
  end

  for {code, message, reason} <- [
        {401, "No auth credentials found", :rejected_key},
        {403, "Key limit exceeded", :rejected_key},
        {402, "Insufficient credits", :no_credit},
        {404, "No endpoints found for a/chat", :unknown_model},
        {400, "a/chat is not a valid model ID", :unknown_model},
        {429, "Rate limit exceeded", :rate_limited},
        {500, "Internal error", :provider_error},
        {503, "No provider available", :provider_error},
        {408, "Request timed out", :timeout},
        {400, "Something else", :failed}
      ] do
    test "ON6 #{code} \"#{message}\" is #{reason}, asked once" do
      configure(status(unquote(code), unquote(message)))

      assert probe() == %{llm: {:error, unquote(reason)}, embedding: {:error, unquote(reason)}}
      assert_received {:request, _, _}
      assert_received {:request, _, _}
      refute_received {:request, _, _}
    end
  end

  test "ON6 an embedding the installation cannot store is not correct" do
    for data <- [
          [%{index: 0, embedding: vector(size() + 1)}],
          [%{index: 0, embedding: vector(size() - 1)}],
          [%{index: 0, embedding: List.duplicate(0.0, size())}],
          [%{index: 0, embedding: "base64"}],
          []
        ] do
      configure(fn
        "/api/v1/embeddings", _ -> embeddings(data)
        path, payload -> ok(path, payload)
      end)

      assert probe() == %{llm: :ok, embedding: {:error, :wrong_dimensions}}
    end
  end

  test "ON6 a language model answer without a message is not correct" do
    for body <- [%{}, %{choices: []}, %{choices: [%{}]}, %{choices: "no"}] do
      configure(fn
        "/api/v1/chat/completions", _ -> {:ok, 200, JSON.encode!(body)}
        path, payload -> ok(path, payload)
      end)

      assert probe() == %{llm: {:error, :failed}, embedding: :ok}
    end
  end

  test "ON6 a failure reported with status 200 is read from its code" do
    configure(fn _, _ ->
      {:ok, 200, JSON.encode!(%{error: %{code: 502, message: "upstream"}})}
    end)

    assert probe().llm == {:error, :provider_error}
  end

  test "ON6 a timeout and an unreachable server are told apart" do
    configure(fn _, _ -> {:error, :timeout} end)
    assert probe().llm == {:error, :timeout}

    configure(fn _, _ -> {:error, {:failed_connect, [{:inet, [:inet], :timeout}]}} end)
    assert probe().llm == {:error, :timeout}

    configure(fn _, _ -> {:error, {:failed_connect, [{:inet, [:inet], :nxdomain}]}} end)
    assert probe().llm == {:error, :unreachable}
  end

  test "ON5 without a language model only the embeddings are asked" do
    configure(&ok/2, llm_model: nil)

    assert probe() == %{llm: :disabled, embedding: :ok}
    assert_received {:request, "/api/v1/embeddings", _}
    refute_received {:request, _, _}
  end

  test "ON5 an installation with local adapters is asked nothing" do
    assert ProbeAi.run(%{ai: NoAiProbe}) == %{llm: :disabled, embedding: :disabled}
  end

  test "ON8 no answer, log or metering row holds the key" do
    for answer <- [
          status(401, "Invalid key #{@key}"),
          fn _, _ -> {:error, {:bad_header, "Bearer " <> @key}} end,
          fn _, _ -> raise "cannot send Bearer #{@key}" end
        ] do
      configure(answer)

      log =
        capture_log(fn ->
          send(self(), {:result, probe()})
        end)

      assert_received {:result, result}
      refute inspect(result) =~ @key
      refute log =~ @key
    end

    refute inspect(rows()) =~ @key
  end

  test "ON6 two probes do not run at the same time" do
    test = self()

    configure(fn path, payload ->
      send(test, {:started, self()})

      receive do
        :go -> ok(path, payload)
      end
    end)

    first = Task.async(&probe/0)
    assert_receive {:started, one}
    second = Task.async(&probe/0)
    refute_receive {:started, _}, 200

    send(one, :go)
    assert_receive {:started, two}, 20_000
    send(two, :go)
    # the lock is asked again after a wait of up to some seconds
    assert_receive {:started, three}, 20_000
    send(three, :go)
    assert_receive {:started, four}, 20_000
    send(four, :go)

    assert Task.await(first) == %{llm: :ok, embedding: :ok}
    assert Task.await(second) == %{llm: :ok, embedding: :ok}
  end
end
