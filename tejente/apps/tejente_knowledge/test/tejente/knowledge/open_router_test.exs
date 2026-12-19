defmodule Tejente.Knowledge.OpenRouterTest.Recorder do
  @moduledoc "A usage log that sends every entry to the test process."
  def record(scope, entry) do
    send(self(), {:usage, scope, entry})
    :ok
  end
end

defmodule Tejente.Knowledge.OpenRouterTest.RaisingRecorder do
  @moduledoc "A usage log that is down: the model call must still answer."
  def record(_scope, _entry), do: raise("the meter is down")
end

defmodule Tejente.Knowledge.OpenRouterTest do
  # AD4, AD5: the HTTP is a function the test passes in.
  # The adapter reads its configuration from the application env. Only the modules of this group write
  # OpenRouter's (or read it while async), so they must not run at the same time as each other.
  # `:embedding_dimensions` is only read, never written: other modules use it while this one runs.
  use ExUnit.Case, async: true, group: :open_router_env

  alias Tejente.Knowledge.Shared.Infrastructure.{OpenRouter, OpenRouterEmbedder, OpenRouterLlm}

  @schema %{
    "type" => "object",
    "required" => ["claims"],
    "properties" => %{"claims" => %{"type" => "array"}}
  }

  @dimensions Application.compile_env!(:tejente_knowledge, :embedding_dimensions)

  setup do
    previous = Application.get_env(:tejente_knowledge, OpenRouter)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:tejente_knowledge, OpenRouter, previous),
        else: Application.delete_env(:tejente_knowledge, OpenRouter)
    end)

    :ok
  end

  # `respond.(sent, call_number)` → `{status, json}`; every request is kept in `calls`.
  defp fake(respond, extra \\ []) do
    {:ok, calls} = Agent.start_link(fn -> [] end)

    post = fn url, headers, body ->
      sent = %{url: url, headers: Map.new(headers), body: JSON.decode!(body)}
      call = Agent.get_and_update(calls, &{length(&1) + 1, &1 ++ [sent]})
      {status, json} = respond.(sent, call)
      {:ok, status, JSON.encode!(json)}
    end

    config =
      [
        api_key: "sk-secret",
        embedding_model: "a/model",
        llm_model: "a/chat",
        post: post,
        retry_delay: 1
      ] ++ extra

    Application.put_env(:tejente_knowledge, OpenRouter, config)
    fn -> Agent.get(calls, & &1) end
  end

  # `[3, 4]` padded with zeros to the size the database holds.
  defp vector, do: [3, 4] ++ List.duplicate(0, @dimensions - 2)
  defp ok(n), do: {200, %{data: for(i <- n..1//-1, do: %{index: i - 1, embedding: vector()})}}
  defp embed(texts, input), do: OpenRouterEmbedder.embed(nil, texts, input)

  describe "embedder" do
    test "AD4 asks for zero-retention providers and returns unit vectors in order" do
      calls = fake(fn s, _ -> ok(length(s.body["input"])) end)

      unit = [0.6, 0.8] ++ List.duplicate(0.0, @dimensions - 2)
      assert {:ok, [^unit, ^unit]} = embed(["one", "two"], :document)

      assert [%{url: "https://openrouter.ai/api/v1/embeddings", headers: headers, body: body}] =
               calls.()

      assert headers["authorization"] == "Bearer sk-secret"

      assert %{
               "model" => "a/model",
               "input" => ["one", "two"],
               "input_type" => "document",
               "provider" => %{"zdr" => true, "data_collection" => "deny"}
             } = body

      assert {:ok, @dimensions} = OpenRouterEmbedder.detect_dimensions()
    end

    test "AD4 says whether the texts are questions or content" do
      calls = fake(fn s, _ -> ok(length(s.body["input"])) end)
      {:ok, _} = embed(["what?"], :query)
      {:ok, _} = embed(["this."], :document)
      assert Enum.map(calls.(), & &1.body["input_type"]) == ["query", "document"]
    end

    test "AD4 can allow any provider" do
      calls = fake(fn s, _ -> ok(length(s.body["input"])) end, zero_retention: false)
      {:ok, _} = embed(["one"], :document)
      refute Map.has_key?(hd(calls.()).body, "provider")
    end

    test "AD4 splits long lists in batches" do
      calls = fake(fn s, _ -> ok(length(s.body["input"])) end)
      assert {:ok, vectors} = embed(List.duplicate("x", 200), :document)
      assert length(vectors) == 200
      assert Enum.map(calls.(), &length(&1.body["input"])) == [96, 96, 8]
    end

    test "AD4 retries rate limits and server errors" do
      calls =
        fake(fn s, call ->
          if call < 3,
            do: {if(call == 1, do: 429, else: 502), %{error: %{message: "slow down"}}},
            else: ok(length(s.body["input"]))
        end)

      assert {:ok, [_]} = embed(["x"], :query)
      assert length(calls.()) == 3
    end

    test "AD4 does not retry a refused request, and never puts the key in the error" do
      calls = fake(fn _, _ -> {401, %{error: %{message: "bad key"}}} end)
      assert {:error, message} = embed(["x"], :query)
      assert message =~ "401 bad key"
      refute message =~ "sk-secret"
      assert length(calls.()) == 1
    end

    test "AD4 refuses a model whose vectors do not fit the database, saying how to fix it" do
      fake(fn _, _ -> {200, %{data: [%{index: 0, embedding: [3, 4]}]}} end)

      assert {:error, message} = embed(["x"], :document)
      assert message =~ "2-dimensional vectors but the database holds #{@dimensions}"
      assert message =~ "TEJENTE_EMBEDDING_DIMENSIONS=2"
      assert message =~ "recreate the database"
      # finding the size of a model is not affected by what the database holds
      assert {:ok, 2} = OpenRouterEmbedder.detect_dimensions()
    end

    test "AD4 refuses an answer with missing vectors" do
      fake(fn _, _ -> ok(1) end)
      assert {:error, message} = embed(["a", "b"], :query)
      assert message =~ "1 embeddings for 2 texts"
    end
  end

  describe "language model" do
    defp model(content, finish \\ "stop") do
      calls =
        fake(fn _, _ ->
          {200, %{choices: [%{message: %{content: content}, finish_reason: finish}]}}
        end)

      {calls, &OpenRouterLlm.generate(nil, Map.put(&1, :schema, @schema))}
    end

    test "AD5 sends the schema and examples, to zero-retention providers, and parses the JSON" do
      {calls, generate} = model("```json\n{\"claims\": []}\n```")

      assert {:ok, %{"claims" => []}} =
               generate.(%{system: "Extract.", prompt: "Text", examples: [%{"a" => 1}]})

      assert [%{url: "https://openrouter.ai/api/v1/chat/completions", body: body}] = calls.()

      assert %{
               "model" => "a/chat",
               "provider" => %{"zdr" => true},
               "response_format" => %{"type" => "json_schema"}
             } = body

      assert [
               %{"role" => "system", "content" => system},
               %{"role" => "user", "content" => "Text"}
             ] = body["messages"]

      assert system =~ ~s("required":["claims"])
      assert system =~ ~s([{"a":1}])
    end

    test "AD5 fails on \"not JSON\" (stop)" do
      {_, generate} = model("not JSON")
      assert {:error, _} = generate.(%{prompt: "x"})
    end

    test "AD5 fails on \"\" (stop)" do
      {_, generate} = model("")
      assert {:error, _} = generate.(%{prompt: "x"})
    end

    # credo:disable-for-next-line Credo.Check.Readability.StringSigils
    test "AD5 fails on \"{\\\"claims\\\": [\" (length)" do
      {_, generate} = model("{\"claims\": [", "length")
      assert {:error, _} = generate.(%{prompt: "x"})
    end
  end

  describe "AI1 metering (ADR-048)" do
    alias Tejente.Knowledge.OpenRouterTest.{RaisingRecorder, Recorder}
    alias Tejente.Knowledge.Shared.Domain.Scope

    defp chat(usage, overrides \\ %{}) do
      Map.merge(
        %{
          model: "a/chat",
          id: "gen_1",
          usage: usage,
          choices: [%{message: %{content: "{}"}, finish_reason: "stop"}]
        },
        overrides
      )
    end

    test "records the network, the member, the key, the tokens and the provider cost" do
      fake(
        fn _, _ ->
          {200,
           chat(%{
             "prompt_tokens" => 10,
             "completion_tokens" => 5,
             "total_tokens" => 15,
             "cost" => 0.25
           })}
        end,
        usage_log: Recorder
      )

      scope =
        Scope.new("estudio", nil, %{actor: "eva", api_key_id: "key_1", api_key_name: "mcp-eva"})

      assert {:ok, %{}} =
               OpenRouterLlm.generate(scope, %{
                 system: "s",
                 prompt: "p",
                 schema: @schema,
                 operation: "extract-claims/3"
               })

      assert_received {:usage, ^scope, entry}
      assert entry.kind == "chat"
      assert entry.operation == "extract-claims/3"
      assert entry.actor_id == "eva"
      assert entry.api_key_id == "key_1"
      assert entry.api_key_name == "mcp-eva"
      assert entry.prompt_tokens == 10
      assert entry.completion_tokens == 5
      assert entry.total_tokens == 15
      assert Decimal.equal?(entry.cost, Decimal.new("0.25"))
      assert entry.cost_source == "provider"
      assert entry.status == "ok"
      assert entry.openrouter_id == "gen_1"
      assert entry.latency_ms >= 0
    end

    test "an embedding is recorded with its operation and item count" do
      fake(
        fn _, _ ->
          {200,
           %{
             data: [%{index: 0, embedding: vector()}],
             usage: %{"prompt_tokens" => 8, "total_tokens" => 8, "cost" => 0.00001}
           }}
        end,
        usage_log: Recorder
      )

      scope = Scope.new("estudio", nil, %{actor: "eva"})
      assert {:ok, [_]} = OpenRouterEmbedder.embed(scope, ["hola"], :query)

      assert_received {:usage, ^scope, entry}
      assert entry.kind == "embedding"
      assert entry.operation == "embedding:query"
      assert entry.meta["items"] == 1
      assert entry.cost_source == "provider"
    end

    test "AI7 records the document, version, job and area of the import that made the call" do
      fake(
        fn _, _ ->
          {200, chat(%{"prompt_tokens" => 10, "completion_tokens" => 5, "cost" => 0.25})}
        end,
        usage_log: Recorder
      )

      caller = %{
        actor: "eva",
        document_id: "document_1",
        document_version: 2,
        job_id: "import_1",
        area: "projects"
      }

      scope = Scope.new("estudio", nil, caller)
      assert {:ok, %{}} = OpenRouterLlm.generate(scope, %{prompt: "p", schema: @schema})
      assert_received {:usage, ^scope, entry}

      assert Map.take(entry, [:document_id, :document_version, :job_id, :area]) == %{
               document_id: "document_1",
               document_version: 2,
               job_id: "import_1",
               area: "projects"
             }
    end

    test "AI7 a call outside an import carries no document" do
      fake(fn _, _ -> {200, chat(%{"cost" => 0.1})} end, usage_log: Recorder)
      scope = Scope.new("estudio", nil, %{actor: "eva"})
      assert {:ok, %{}} = OpenRouterLlm.generate(scope, %{prompt: "p", schema: @schema})
      assert_received {:usage, ^scope, entry}
      assert entry[:document_id] == nil and entry[:job_id] == nil
    end

    test "a missing cost is stored as cost_source none, never as a silent zero" do
      fake(fn _, _ -> {200, chat(%{"prompt_tokens" => 3, "completion_tokens" => 1})} end,
        usage_log: Recorder
      )

      assert {:ok, _} =
               OpenRouterLlm.generate(nil, %{prompt: "x", schema: @schema, operation: "chat"})

      assert_received {:usage, nil, entry}
      assert entry.cost_source == "none"
      assert Decimal.equal?(entry.cost, Decimal.new(0))
    end

    test "a retried call leaves one entry, with the number of attempts" do
      fake(
        fn _, call ->
          if call == 1,
            do: {502, %{error: %{message: "upstream"}}},
            else: {200, chat(%{"prompt_tokens" => 1, "completion_tokens" => 1, "cost" => 0.1})}
        end,
        usage_log: Recorder
      )

      assert {:ok, _} = OpenRouterLlm.generate(nil, %{prompt: "x", schema: @schema})
      assert_received {:usage, nil, entry}
      assert entry.meta["attempts"] == 2
      assert entry.status == "ok"
    end

    test "a failed call leaves an error entry with cost 0" do
      fake(fn _, _ -> {500, %{error: %{message: "down"}}} end, usage_log: Recorder)

      assert {:error, message} = OpenRouterLlm.generate(nil, %{prompt: "x", schema: @schema})
      assert message =~ "500 down"
      assert_received {:usage, nil, entry}
      assert entry.status == "error"
      assert entry.meta["attempts"] == 3
      assert entry.error =~ "500 down"
      assert Decimal.equal?(entry.cost, Decimal.new(0))
    end

    test "a broken meter never changes the model's answer" do
      fake(
        fn _, _ ->
          {200, chat(%{"prompt_tokens" => 1, "completion_tokens" => 1, "cost" => 0.1})}
        end,
        usage_log: RaisingRecorder
      )

      assert {:ok, %{}} =
               OpenRouterLlm.generate(nil, %{prompt: "x", schema: @schema, operation: "chat"})
    end
  end
end
