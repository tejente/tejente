defmodule Tejente.Knowledge.OpenRouterDecisionsTest.Recorder do
  @moduledoc "A usage log that sends every entry to the test process."
  def record(_scope, entry) do
    send(self(), {:usage, entry})
    :ok
  end
end

defmodule Tejente.Knowledge.OpenRouterDecisionsTest do
  @moduledoc "AD6 (GP12): the decisions adapter, with the HTTP a function the test passes in. No real calls."
  # The adapter reads its configuration from the application env. Only the modules of this group write
  # OpenRouter's (or read it while async), so they must not run at the same time as each other.
  use ExUnit.Case, async: true, group: :open_router_env

  alias Tejente.Knowledge.Claims.Domain.Claim
  alias Tejente.Knowledge.OpenRouterDecisionsTest.Recorder
  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.{OpenRouter, OpenRouterDecisions}

  @question "Which carpentry supplier do we use in Benimaclet?"
  @claim %Claim{
    id: "claim_1",
    text: "Maderas Soler supplies the carpentry in Benimaclet.",
    scope: %{"place" => "Benimaclet"},
    area: "projects",
    version: 2
  }

  setup do
    previous = Application.get_env(:tejente_knowledge, OpenRouter)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:tejente_knowledge, OpenRouter, previous),
        else: Application.delete_env(:tejente_knowledge, OpenRouter)
    end)

    :ok
  end

  defp fake(respond, extra \\ []) do
    {:ok, calls} = Agent.start_link(fn -> [] end)

    post = fn url, headers, body ->
      sent = %{url: url, headers: Map.new(headers), body: JSON.decode!(body)}
      call = Agent.get_and_update(calls, &{length(&1) + 1, &1 ++ [sent]})
      {status, json} = respond.(sent, call)
      {:ok, status, JSON.encode!(json)}
    end

    Application.put_env(
      :tejente_knowledge,
      OpenRouter,
      [api_key: "sk-secret", post: post, retry_delay: 1, usage_log: Recorder] ++ extra
    )

    fn -> Agent.get(calls, & &1) end
  end

  defp noul(score, confidence \\ 0.9),
    do:
      {200,
       %{
         id: "dec_1",
         model: "liquid/d1.3",
         answers: %{"answers" => %{"noul" => score, "confidence" => confidence}},
         usage: %{input_tokens: 120, output_tokens: 1, cost: 0.00042}
       }}

  defp judge,
    do:
      OpenRouterDecisions.judge(
        Scope.new("acme", nil, %{actor: "marta", area: "projects"}),
        @question,
        @claim
      )

  describe "AD6 the request" do
    test "AD6 sends the claim as state and the question as the instruction, to zero-retention providers" do
      calls = fake(fn _, _ -> noul(0.93, 0.88) end)

      assert {:ok,
              %{
                answers?: true,
                score: 0.93,
                confidence: 0.88,
                model: "liquid/d1.3",
                cached?: false
              }} =
               judge()

      assert [%{url: url, headers: headers, body: body}] = calls.()
      assert url == "https://openrouter.ai/api/v1/decisions"
      assert headers["authorization"] == "Bearer sk-secret"

      assert %{
               "model" => "liquid/d1.3",
               "state" => state,
               "questions" => %{"answers" => %{"type" => "noul", "instructions" => instructions}},
               "provider" => %{"zdr" => true, "data_collection" => "deny"}
             } = body

      assert state =~ "Maderas Soler supplies the carpentry in Benimaclet."
      assert instructions =~ @question
      assert instructions =~ "data"
      refute instructions =~ "Maderas Soler"
      refute Map.has_key?(body, "reference_date")
    end

    test "AD6 judge_model of the configuration is the model asked" do
      calls = fake(fn _, _ -> noul(0.1) end, judge_model: "liquid/d1.2")
      assert {:ok, %{answers?: false}} = judge()
      assert [%{body: %{"model" => "liquid/d1.2"}}] = calls.()
      assert OpenRouterDecisions.model(nil) == "liquid/d1.2"
    end

    test "AD6 the default model is liquid/d1.3" do
      fake(fn _, _ -> noul(0.1) end)
      assert OpenRouterDecisions.model(nil) == "liquid/d1.3"
    end
  end

  describe "AD6 retries and refusals" do
    test "AD6 a 429 and a 5xx are retried" do
      calls =
        fake(fn
          _, 1 -> {429, %{error: %{message: "slow down"}}}
          _, 2 -> {503, %{error: %{message: "down"}}}
          _, _ -> noul(0.9)
        end)

      assert {:ok, %{score: 0.9}} = judge()
      assert length(calls.()) == 3
    end

    test "AD6 a rejection (400, model not served) is not retried and is an error" do
      calls = fake(fn _, _ -> {400, %{error: %{message: "model liquid/d1.3 not found"}}} end)
      assert {:error, message} = judge()
      assert message =~ "400"
      assert length(calls.()) == 1
    end

    test "AD6 anything but a noul answer is an error" do
      for body <- [
            %{answers: %{"answers" => %{"type" => "refusal"}}},
            %{
              answers: %{"answers" => %{"type" => "choice", "choice" => "a", "confidence" => 0.9}}
            },
            %{answers: %{"answers" => %{"noul" => "high", "confidence" => 0.9}}},
            %{answers: %{"answers" => %{"noul" => 1.4, "confidence" => 0.9}}},
            %{answers: %{"answers" => %{"noul" => 0.9}}},
            %{answers: %{"other" => %{"noul" => 0.9, "confidence" => 0.9}}},
            %{answers: nil},
            %{}
          ] do
        fake(fn _, _ -> {200, body} end)
        assert {:error, _} = judge(), "expected an error for #{inspect(body)}"
      end
    end

    test "AD6 the key is never in the error" do
      fake(fn _, _ -> {401, %{error: %{message: "bad key"}}} end)
      assert {:error, message} = judge()
      refute message =~ "sk-secret"
    end
  end

  describe "GP12 metering" do
    test "GP12 every judgement is recorded as judge_answer of kind decision, with cost, tokens, actor and area" do
      fake(fn _, _ -> noul(0.9) end)
      assert {:ok, _} = judge()

      assert_received {:usage,
                       %{
                         kind: "decision",
                         operation: "judge_answer",
                         model: "liquid/d1.3",
                         actor_id: "marta",
                         area: "projects",
                         prompt_tokens: 120,
                         completion_tokens: 1,
                         status: "ok"
                       } = entry}

      assert Decimal.eq?(entry.cost, Decimal.from_float(0.00042))
    end

    test "GP12 a failed judgement is recorded too, with no cost" do
      fake(fn _, _ -> {400, %{error: %{message: "nope"}}} end)
      assert {:error, _} = judge()
      assert_received {:usage, %{operation: "judge_answer", status: "error", kind: "decision"}}
    end
  end
end
