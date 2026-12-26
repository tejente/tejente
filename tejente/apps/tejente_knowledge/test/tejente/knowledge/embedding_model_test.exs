defmodule Tejente.Knowledge.EmbeddingModelTest do
  # Guards for ADR-019: every vector records its embedding model and models are never compared.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Gaps.Application.ReportGap
  alias Tejente.Knowledge.Search.Application.{CheckEmbeddingModel, Explore, Search}
  alias Tejente.Knowledge.Subscriptions.Application.Subscribe
  alias Tejente.Knowledge.Test.InMemory.{Env, OMap, UsageLog}

  @wool "Ventilated facade insulation uses 8 cm mineral wool in zone B."
  @question "Which supplier in Castellón?"

  defp switch_model(w), do: Env.update(w.env, &%{&1 | embedder_model: "other-model"})
  defp ask(w), do: {:ok, _} = Search.run(w.d, "pedro", %{question: @question})

  defp follow(w),
    do: {:ok, _} = Subscribe.run(w.d, "pedro", %{request_id: req(), target: %{query: @wool}})

  defp popular(w) do
    {:ok, r} = Explore.run(w.d, "pedro", %{mode: :popular})
    Enum.map(r.items, & &1.question)
  end

  describe "embedding model" do
    test "EM2 is recorded with every stored vector" do
      w = setup()
      active_claim(w, area: "building-solutions", text: @wool)

      {:ok, _} =
        ReportGap.run(w.d, "pedro", %{request_id: req(), question: "Who approves roof changes?"})

      follow(w)
      ask(w)

      model = w.d.embedder.model(w.d.scope)
      index = db(w).vectors |> OMap.values() |> Enum.map(& &1.meta.model)
      # the claim, the reported gap and the one the unanswered search registered by itself (GP1)
      assert index == [model, model, model]
      assert db(w).gaps |> OMap.values() |> Enum.map(& &1.vector_model) == [model, model]
      assert %{model: ^model} = (db(w).subscriptions |> OMap.values() |> hd()).target
      assert hd(UsageLog.entries(w.d.scope)).vector_model == model
    end

    test "EM2 is checked against the index at startup" do
      w = setup()
      # empty index
      assert CheckEmbeddingModel.run(w.d) == :ok
      active_claim(w, area: "building-solutions", text: @wool)
      assert CheckEmbeddingModel.run(w.d) == :ok

      switch_model(w)

      assert {:error, %{code: :mixed_embedding_models}} = CheckEmbeddingModel.run(w.d)
    end

    test "EM3 the size of the vectors is checked against the index at startup" do
      w = setup()
      # an empty index of this adapter has no size
      assert CheckEmbeddingModel.run(w.d, 7) == :ok

      active_claim(w, area: "building-solutions", text: @wool)
      size = w.d.vectors.dimensions(w.d.scope)
      assert CheckEmbeddingModel.run(w.d, size) == :ok

      assert {:error, %{code: :wrong_embedding_dimensions, message: message}} =
               CheckEmbeddingModel.run(w.d, size + 1)

      for text <- ["TEJENTE_EMBEDDING_DIMENSIONS", "#{size}", "#{size + 1}"],
          do: assert(message =~ text)
    end

    test "EM2 a query subscription of another model does not fire" do
      w = setup()
      follow(w)
      switch_model(w)

      active_claim(w, area: "building-solutions", text: @wool)

      assert delivered(w, "pedro") == []
    end

    test "EM2 subscribing again refreshes the vector of the query" do
      w = setup()
      follow(w)
      switch_model(w)

      follow(w)
      active_claim(w, area: "building-solutions", text: @wool)

      assert length(delivered(w, "pedro")) == 1
    end

    test "EM2 explore does not group questions embedded by another model" do
      w = setup()
      ask(w)
      assert @question in popular(w)

      switch_model(w)

      refute @question in popular(w)
    end
  end
end
