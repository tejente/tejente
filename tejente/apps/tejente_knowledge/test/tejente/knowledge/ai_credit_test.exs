defmodule Tejente.Knowledge.AiCreditTest.Meter do
  @moduledoc "A usage log that sends every entry to the test process and answers the spend the test left."
  def record(scope, entry) do
    send(self(), {:usage, scope && scope.network_id, entry})
    :ok
  end

  def credit_spent(scope, since) do
    send(self(), {:read_credit, scope.network_id, since})
    answer(:credit_spent)
  end

  def month_spent(_scope, month) do
    send(self(), {:read_month, month})
    answer({:month_spent, month})
  end

  def spent(key, usd), do: Process.put({__MODULE__, key}, usd)

  defp answer(key) do
    case Process.get({__MODULE__, key}, "0") do
      :raise -> raise "the database is down"
      :exit -> exit(:timeout)
      usd -> Decimal.new(usd)
    end
  end
end

defmodule Tejente.Knowledge.AiCreditTest.Keys do
  @moduledoc "Who pays each network, as the web gives it."
  def put(network, answer), do: Process.put({__MODULE__, network}, answer)
  def load(network), do: Process.get({__MODULE__, network}, :none)
  def result(_network, _revision, _result), do: :ok
end

defmodule Tejente.Knowledge.AiCreditTest do
  # AIK7-AIK10: the calls paid with an AI credit and what stops them before they leave.
  use ExUnit.Case, async: true, group: :open_router_env

  alias __MODULE__.{Keys, Meter}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.{DomainError, Scope}

  alias Tejente.Knowledge.Shared.Infrastructure.{
    OpenRouter,
    OpenRouterDecisions,
    OpenRouterEmbedder,
    OpenRouterLlm
  }

  @instance "sk-or-v1-of-the-instance"
  @own "sk-or-v1-of-the-network-estudio"
  @granted ~U[2026-12-27 10:00:00.123456Z]
  @now ~U[2026-12-28 09:00:00.000Z]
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

  defp configure(extra \\ []) do
    test = self()

    post = fn url, headers, body ->
      path = String.replace_prefix(url, "https://openrouter.ai/api/v1", "")
      "Bearer " <> key = Map.new(headers)["authorization"]
      send(test, {:request, path, key, body})
      {status, json} = answer(path)
      {:ok, status, JSON.encode!(json)}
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
          clock: fn -> @now end,
          post: post
        ],
        extra
      )
    )
  end

  defp answer("/embeddings"),
    do:
      {200,
       %{
         data: [%{index: 0, embedding: List.duplicate(1.0, @dimensions)}],
         usage: %{cost: 0.25}
       }}

  defp answer("/decisions"),
    do: {200, %{answers: %{answers: %{type: "noul", noul: 0.9, confidence: 0.8}}}}

  defp answer("/chat/completions"),
    do: {200, %{choices: [%{message: %{content: "{}"}, finish_reason: "stop"}]}}

  defp credit(usd \\ "1.00", cap \\ "100.00"),
    do:
      {:credit,
       %{credit_usd: Decimal.new(usd), granted_at: @granted, monthly_cap_usd: Decimal.new(cap)}}

  defp estudio, do: Scope.new("estudio", nil, %{actor: "ana"})
  defp embed(scope), do: OpenRouterEmbedder.embed(scope, ["one"], :query)

  defp chat(scope),
    do: OpenRouterLlm.generate(scope, %{system: "s", prompt: "p", schema: %{}, operation: "x/1"})

  defp judge(scope), do: OpenRouterDecisions.judge(scope, "why?", %{text: "because", scope: %{}})

  defp calls,
    do: [{&embed/1, "/embeddings"}, {&chat/1, "/chat/completions"}, {&judge/1, "/decisions"}]

  defp refused(code) do
    for {call, _path} <- calls(), do: assert({:error, ^code} = call.(estudio()))
    refute_received {:request, _, _, _}
    refute_received {:usage, _, _}
  end

  test "AIK7 with credit left every kind of call goes with the instance's key and is marked" do
    Keys.put("estudio", credit())
    Meter.spent(:credit_spent, "0.999")

    for {call, path} <- calls() do
      assert {:ok, _} = call.(estudio())
      assert_received {:request, ^path, @instance, _}

      assert_received {:usage, "estudio",
                       %{status: "ok", key_source: "instance", ai_credit: true}}
    end

    # since the grant, to the millisecond the rows are written with
    assert_received {:read_credit, "estudio", ~U[2026-12-27 10:00:00.123Z]}
    assert_received {:read_month, ~D[2026-12-01]}
  end

  test "AIK9 a spent credit sends nothing and writes nothing, whatever the call" do
    Keys.put("estudio", credit())

    for spent <- ["1.00", "1.0000000001", "3"] do
      Meter.spent(:credit_spent, spent)
      refused(:ai_credit_exhausted)
    end
  end

  test "AIK9 the month's cap stops a network with credit left, until the cap or the month changes" do
    Keys.put("estudio", credit("1.00", "5.00"))
    Meter.spent({:month_spent, ~D[2026-12-01]}, "5.00")
    refused(:instance_ai_credit_exhausted)

    Keys.put("estudio", credit("1.00", "5.01"))
    assert {:ok, _} = embed(estudio())

    Keys.put("estudio", credit("1.00", "5.00"))
    configure(clock: fn -> ~U[2027-01-01 00:00:00.000Z] end)
    assert {:ok, _} = embed(estudio())
    assert_received {:read_month, ~D[2027-01-01]}
  end

  test "AIK9 a spent credit is told before the cap of the instance" do
    Keys.put("estudio", credit("1.00", "5.00"))
    Meter.spent(:credit_spent, "1.00")
    Meter.spent({:month_spent, ~D[2026-12-01]}, "9")
    refused(:ai_credit_exhausted)
  end

  test "AIK9 a spend that cannot be read sends nothing" do
    Keys.put("estudio", credit())

    for failing <- [:credit_spent, {:month_spent, ~D[2026-12-01]}], how <- [:raise, :exit] do
      Meter.spent(failing, how)

      ExUnit.CaptureLog.capture_log(fn -> refused(:ai_credit_unavailable) end)

      Meter.spent(failing, "0")
    end

    configure(usage_log: nil)
    ExUnit.CaptureLog.capture_log(fn -> refused(:ai_credit_unavailable) end)
  end

  test "AIK7 a network of the instance sends the same request and reads no spend" do
    assert {:ok, _} = embed(estudio())
    assert_received {:request, _, @instance, body}
    assert_received {:usage, "estudio", %{key_source: "instance", ai_credit: false}}
    refute_received {:read_credit, _, _}
    refute_received {:read_month, _}

    Keys.put("estudio", credit())
    assert {:ok, _} = embed(estudio())
    assert_received {:request, _, @instance, ^body}
  end

  test "AIK7 a key of its own does not count nor read, and failing it does not use the credit" do
    Keys.put(
      "estudio",
      {:ready, %{secret: fn -> @own end, revision: @granted, failing?: false}}
    )

    assert {:ok, _} = embed(estudio())
    assert_received {:request, _, @own, _}
    assert_received {:usage, "estudio", %{key_source: "network", ai_credit: false}}
    refute_received {:read_credit, _, _}
    refute_received {:read_month, _}

    configure(post: fn _, _, _ -> {:ok, 402, JSON.encode!(%{error: %{message: "no"}})} end)
    assert {:error, :network_ai_key} = embed(estudio())
    refute_received {:read_credit, _, _}
  end

  test "AIK10 who searches or writes is told why, with no amounts" do
    d = %Deps{scope: estudio(), embedder: OpenRouterEmbedder}

    for {code, spent, month} <- [
          {:ai_credit_exhausted, "1.00", "0"},
          {:instance_ai_credit_exhausted, "0", "5.00"},
          {:ai_credit_unavailable, :raise, "0"}
        ] do
      Keys.put("estudio", credit("1.00", "5.00"))
      Meter.spent(:credit_spent, spent)
      Meter.spent({:month_spent, ~D[2026-12-01]}, month)

      ExUnit.CaptureLog.capture_log(fn ->
        error = assert_raise DomainError, fn -> Context.embed!(d, ["one"], :query) end
        assert error.code == code
        refute error.message =~ ~r/\d|\$|USD/
      end)
    end

    refute_received {:request, _, _, _}
  end
end
