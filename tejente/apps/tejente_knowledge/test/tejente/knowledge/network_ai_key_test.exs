defmodule Tejente.Knowledge.NetworkAiKeyTest.Keys do
  @moduledoc "The keys of the networks, as the web gives them; the calls run in the process of the test."
  def put(network, answer), do: Process.put({__MODULE__, network}, answer)

  def load(network) do
    send(self(), {:asked, network})

    case Process.get({__MODULE__, network}, :none) do
      :raise -> raise "the database is down"
      answer -> answer
    end
  end

  def result(network, revision, result) do
    send(self(), {:result, network, revision, result})
    if Process.get(:recording_fails), do: raise("the database is down"), else: :ok
  end
end

defmodule Tejente.Knowledge.NetworkAiKeyTest.Meter do
  @moduledoc "A usage log that sends every entry to the test process."
  def record(scope, entry) do
    send(self(), {:usage, scope && scope.network_id, entry})
    :ok
  end
end

defmodule Tejente.Knowledge.NetworkAiKeyTest do
  # AIK2-AIK5: which key pays a call, what happens when the one of the network fails, and the test of a key.
  use ExUnit.Case, async: true, group: :open_router_env

  import ExUnit.CaptureLog

  alias __MODULE__.{Keys, Meter}
  alias Tejente.Knowledge.Shared.Application.{CheckNetworkAiKey, Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.{DomainError, Scope}

  alias Tejente.Knowledge.Shared.Infrastructure.{
    NoAiProbe,
    OpenRouter,
    OpenRouterDecisions,
    OpenRouterEmbedder,
    OpenRouterLlm,
    OpenRouterProbe
  }

  @instance "sk-or-v1-of-the-instance"
  @own "sk-or-v1-of-the-network-estudio"
  @revision ~U[2026-12-24 10:00:00.000001Z]
  @dimensions Application.compile_env!(:tejente_knowledge, :embedding_dimensions)

  setup do
    previous = Application.get_env(:tejente_knowledge, OpenRouter)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:tejente_knowledge, OpenRouter, previous),
        else: Application.delete_env(:tejente_knowledge, OpenRouter)
    end)

    configure()
    :ok
  end

  # `answer.(path)` is `{status, json}`; every request tells the test its path and the key it went with
  defp configure(answer \\ &good/1, extra \\ []) do
    respond = fn url, headers ->
      path = String.replace_prefix(url, "https://openrouter.ai/api/v1", "")
      "Bearer " <> key = Map.new(headers)["authorization"]
      send(self(), {:request, path, key})

      case answer.(path) do
        {:error, _} = error -> error
        {status, json} -> {:ok, status, JSON.encode!(json)}
      end
    end

    Application.put_env(
      :tejente_knowledge,
      OpenRouter,
      Keyword.merge(
        [
          api_key: @instance,
          embedding_model: "a/embed",
          llm_model: "a/chat",
          judge_model: "a/judge",
          usage_log: Meter,
          retry_delay: 1,
          network_key: {Keys, :load},
          network_key_result: {Keys, :result},
          post: fn url, headers, _body -> respond.(url, headers) end,
          get: respond
        ],
        extra
      )
    )
  end

  defp good("/key"), do: {200, %{data: %{label: "sk-or-v1-abc...xyz", is_management_key: false}}}

  defp good("/embeddings"),
    do: {200, %{data: [%{index: 0, embedding: List.duplicate(1.0, @dimensions)}]}}

  defp good("/decisions"),
    do: {200, %{answers: %{answers: %{type: "noul", noul: 0.9, confidence: 0.8}}}}

  defp good("/chat/completions"),
    do: {200, %{choices: [%{message: %{content: "{}"}, finish_reason: "stop"}]}}

  defp refuse(status, error \\ %{message: "no"}), do: fn _ -> {status, %{error: error}} end

  defp ready(key \\ @own, failing? \\ false),
    do: {:ready, %{secret: fn -> key end, revision: @revision, failing?: failing?}}

  defp estudio, do: Scope.new("estudio", nil, %{actor: "ana"})
  defp embed(scope), do: OpenRouterEmbedder.embed(scope, ["one"], :query)

  defp chat(scope),
    do: OpenRouterLlm.generate(scope, %{system: "s", prompt: "p", schema: %{}, operation: "x/1"})

  defp judge(scope), do: OpenRouterDecisions.judge(scope, "why?", %{text: "because", scope: %{}})

  describe "AIK3 which key pays" do
    test "AIK3 every kind of call of a network with a key goes with it, and is metered as its own" do
      Keys.put("estudio", ready())

      for {call, path} <- [
            {&embed/1, "/embeddings"},
            {&chat/1, "/chat/completions"},
            {&judge/1, "/decisions"}
          ] do
        assert {:ok, _} = call.(estudio())
        assert_received {:request, ^path, @own}
        assert_received {:usage, "estudio", %{status: "ok", key_source: "network"}}
      end

      refute_received {:request, _, @instance}
      refute_received {:result, _, _, _}
    end

    test "AIK3 a network without one, and a call of the instance, go with the one of the instance" do
      Keys.put("estudio", ready())

      assert {:ok, _} = embed(Scope.new("taller"))
      assert_received {:request, _, @instance}
      assert_received {:usage, "taller", %{key_source: "instance"}}
      assert_received {:asked, "taller"}

      for scope <- [nil, Scope.new("_instance")] do
        assert {:ok, _} = embed(scope)
        assert_received {:request, _, @instance}
        assert_received {:usage, _, %{key_source: "instance"}}
      end

      refute_received {:asked, _}
      refute_received {:request, _, @own}
    end

    test "AIK3 two networks at once never mix their keys" do
      test = self()

      for {network, key} <- [{"estudio", @own}, {"taller", "sk-or-v1-of-the-network-taller"}] do
        Task.async(fn ->
          Keys.put(network, ready(key))

          for _ <- 1..20 do
            {:ok, _} = embed(Scope.new(network))
            assert_received {:request, _, ^key}
            refute_received {:request, _, _}
          end

          send(test, {:done, network})
        end)
      end
      |> Task.await_many()

      assert_received {:done, "estudio"}
      assert_received {:done, "taller"}
    end

    test "AIK3 it is asked on every call, so a change counts from the next one" do
      Keys.put("estudio", ready())
      {:ok, _} = embed(estudio())
      Keys.put("estudio", :none)
      {:ok, _} = embed(estudio())
      assert_received {:request, _, @own}
      assert_received {:request, _, @instance}
    end

    test "AIK3 without the function of the web every call goes with the one of the instance" do
      configure(&good/1, network_key: nil)
      assert {:ok, _} = embed(estudio())
      assert_received {:request, _, @instance}
    end
  end

  describe "AIK4 the key of the network fails" do
    for {status, reason} <- [{401, :rejected_key}, {402, :no_credit}, {403, :refused}] do
      test "AIK4 a #{status} is told and kept, and nothing goes with the one of the instance" do
        configure(refuse(unquote(status)))
        Keys.put("estudio", ready())

        assert {:error, :network_ai_key} = embed(estudio())
        assert_received {:request, _, @own}
        refute_received {:request, _, _}
        assert_received {:result, "estudio", @revision, {:failed, unquote(reason)}}
        assert_received {:usage, "estudio", %{status: "error", key_source: "network"}}
      end
    end

    for {name, answer} <- [
          {"unreadable", {:unreadable, @revision}},
          {"that cannot be loaded", :raise}
        ] do
      test "AIK4 one #{name} sends nothing: it is not taken as having none" do
        Keys.put("estudio", unquote(Macro.escape(answer)))
        capture_log(fn -> assert {:error, :network_ai_key} = embed(estudio()) end)
        refute_received {:request, _, _}
        assert_received {:usage, "estudio", %{status: "error", key_source: "network"}}
      end
    end

    test "AIK4 a limit of requests, a failure of OpenRouter, moderated text and a cut are not its fault" do
      Keys.put("estudio", ready())

      moderated = %{message: "flagged", metadata: %{reasons: ["violence"], flagged_input: "x"}}

      for answer <- [
            refuse(429),
            refuse(502),
            refuse(400),
            refuse(403, moderated),
            fn _ -> {:error, :timeout} end
          ] do
        configure(answer)
        assert {:error, message} = embed(estudio())
        assert is_binary(message)
      end

      refute_received {:result, _, _, _}
      refute_received {:request, _, @instance}
    end

    test "AIK4 the next good call clears it; one that was well writes nothing" do
      Keys.put("estudio", ready(@own, true))
      assert {:ok, _} = embed(estudio())
      assert_received {:result, "estudio", @revision, :ok}
      Keys.put("estudio", ready())
      assert {:ok, _} = embed(estudio())
      refute_received {:result, _, _, _}
    end

    test "AIK4 the same refusals of the key of the instance are told as before" do
      configure(refuse(402))
      assert {:error, "OpenRouter /embeddings failed" <> _} = embed(Scope.new("taller"))
      refute_received {:result, _, _, _}
    end

    test "AIK4 a failure to keep the result never changes the answer" do
      Process.put(:recording_fails, true)
      Keys.put("estudio", ready(@own, true))
      assert capture_log(fn -> assert {:ok, _} = embed(estudio()) end) =~ "was not recorded"
    end

    test "AIK4 who searches or writes is told whose key it is and who can fix it" do
      configure(refuse(402))
      Keys.put("estudio", ready())
      d = %Deps{scope: estudio(), embedder: OpenRouterEmbedder}

      error = assert_raise DomainError, fn -> Context.embed!(d, ["one"], :query) end
      assert error.code == :network_ai_key
      assert error.message =~ "administrators"
      refute error.message =~ "402"
    end

    test "AIK1 the key is in no error, log or metering row" do
      configure(refuse(401, %{message: "bad key " <> @own}))
      Keys.put("estudio", ready())

      log = capture_log(fn -> assert {:error, _} = embed(estudio()) end)
      refute log =~ @own
      assert_received {:usage, _, entry}
      refute inspect(entry) =~ @own
      assert entry.error =~ "[key]"
    end
  end

  describe "AIK6 the instance demands a key of its own" do
    test "AIK6 without it nothing is sent nor metered, whatever the kind of call" do
      Keys.put("estudio", :required)

      for call <- [&embed/1, &chat/1, &judge/1],
          do: assert({:error, :network_ai_key_missing} = call.(estudio()))

      refute_received {:request, _, _}
      refute_received {:usage, _, _}
      refute_received {:result, _, _, _}
    end

    test "AIK6 who searches or writes is told that the network is not fully set up" do
      Keys.put("estudio", :required)
      d = %Deps{scope: estudio(), embedder: OpenRouterEmbedder}
      error = assert_raise DomainError, fn -> Context.embed!(d, ["one"], :query) end
      assert error.code == :network_ai_key_missing
      assert error.message =~ "not fully set up"
    end
  end

  describe "AIK2 the test of a key" do
    defp check(extra \\ %{}) do
      CheckNetworkAiKey.run(
        Map.merge(
          %{
            ai: OpenRouterProbe,
            network: "estudio",
            actor: "ana",
            secret: fn -> @own end,
            judge?: true
          },
          extra
        )
      )
    end

    test "AIK2 asks for the key and then each model once, with that key, metered in the network" do
      assert :ok = check()

      for path <- ["/key", "/embeddings", "/chat/completions", "/decisions"],
          do: assert_received({:request, ^path, @own})

      refute_received {:request, _, _}

      for _ <- 1..3 do
        assert_received {:usage, "estudio",
                         %{operation: "key_check", key_source: "network", actor_id: "ana"}}
      end

      refute_received {:asked, _}
      refute_received {:result, _, _, _}
    end

    test "AIK2 only the models that are configured" do
      configure(&good/1, llm_model: nil)
      assert :ok = check(%{judge?: false})
      refute_received {:request, "/chat/completions", _}
      refute_received {:request, "/decisions", _}
    end

    test "AIK2 a management key and one that is not valid ask no model" do
      for {answer, reason} <- [
            {{200, %{data: %{is_management_key: true}}}, :management_key},
            {{200, %{data: %{is_provisioning_key: true}}}, :management_key},
            {{401, %{error: %{message: "no"}}}, :rejected_key},
            {{200, %{}}, :failed},
            {{503, %{}}, :provider_error},
            {{:error, :timeout}, :timeout}
          ] do
        configure(fn "/key" -> answer end)
        assert {:error, {:key, ^reason}} = check()
      end

      refute_received {:request, "/embeddings", _}
    end

    test "AIK2 says which model failed and why, and asks no more" do
      for {path, step} <- [
            {"/embeddings", :embedding},
            {"/chat/completions", :llm},
            {"/decisions", :judge}
          ],
          {status, reason} <- [{402, :no_credit}, {403, :refused}, {404, :unknown_model}] do
        configure(fn
          ^path -> {status, %{error: %{message: "no"}}}
          other -> good(other)
        end)

        assert {:error, {^step, ^reason}} = check()
      end
    end

    test "AIK2 an installation with no external model has nothing to test it with" do
      assert {:error, {:key, :disabled}} = check(%{ai: NoAiProbe})
    end

    test "AIK2 what raises is a failure with no detail" do
      configure(fn _ -> raise "with " <> @own end)
      log = capture_log(fn -> assert {:error, {:key, :failed}} = check() end)
      refute log =~ @own
    end
  end
end
