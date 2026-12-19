defmodule Tejente.Knowledge.EmbeddingInputTest do
  # Guards for ADR-027: each text is embedded as what it is, a question or content.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Claims.Application.Propose
  alias Tejente.Knowledge.Gaps.Application.ReportGap
  alias Tejente.Knowledge.Search.Application.Search
  alias Tejente.Knowledge.Subscriptions.Application.Subscribe
  alias Tejente.Knowledge.Test.InMemory.HashingEmbedder

  @wool "Ventilated facade insulation uses 8 cm mineral wool in zone B."
  @question "Which insulation do we use?"

  # Records the input kind of every embedding call in the test process.
  defmodule Recording do
    @moduledoc false
    def calls, do: Process.get({__MODULE__, :calls}, [])
    defdelegate model(scope), to: HashingEmbedder

    def embed(scope, texts, input) do
      Process.put({__MODULE__, :calls}, calls() ++ [input])
      HashingEmbedder.embed(scope, texts, input)
    end
  end

  defp recording do
    w = setup()
    %{w | d: %{w.d | embedder: Recording}}
  end

  describe "embedding input" do
    test "EM1 claims are content" do
      w = recording()
      {:ok, _} = Propose.run(w.d, "pedro", cmd(area: "building-solutions", text: @wool))
      assert Recording.calls() == [:document]
    end

    test "EM1 searches, reported gaps and subscribed queries are questions" do
      w = recording()
      {:ok, _} = Search.run(w.d, "pedro", %{question: @question})
      {:ok, _} = ReportGap.run(w.d, "pedro", %{request_id: req(), question: @question})

      {:ok, _} =
        Subscribe.run(w.d, "pedro", %{request_id: req(), target: %{query: @question}})

      assert Recording.calls() == [:query, :query, :query]
    end
  end
end
