defmodule TejenteWeb.Mcp.ExploreVolumeTest do
  # SPRINT-034 (ADR-071): what `explore` shows a partial reader of others' questions is decided once per
  # group of questions and for a bounded number of them, so its cost does not grow with the log. In a
  # network of simulation made by this test (never Laura's).
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  alias Tejente.Knowledge.Search.Application.Explore
  alias Tejente.Knowledge.Shared.Infrastructure.HashingEmbedder
  alias TejenteWeb.Composition
  alias TejenteWeb.Test.NoLeakWorld, as: World

  @rows 3000
  @distinct 300

  setup_all do
    real_connections()
    use_disk_vault()
    start_server()
  end

  test "NL7 popular and likely_gaps stay fast for a partial reader with #{@rows} questions", %{
    port: port
  } do
    w =
      World.build(port,
        areas: ~w(publica comercial finanzas),
        content: %{pub: :claim, fin: :claim},
        visibility: %{"finanzas" => "invisible"}
      )

    deps = Composition.scheduled_deps(w.network)

    for i <- 1..@rows do
      # #{@distinct} different questions, asked over and over; half of the times unanswered
      k = rem(i, @distinct)

      # one of them the asker gets answered, by the claim of `publica`
      question =
        if k == 1, do: World.question(:pub), else: "alpha#{k} beta#{k * 7} gamma#{k * 13}?"

      answered = rem(i, 2) == 0

      :ok =
        deps.usage.record(deps.scope, %{
          at: DateTime.add(DateTime.utc_now(), -i, :second),
          actor: "boss",
          question: question,
          areas: nil,
          answered: answered,
          outcome: if(answered, do: :answered, else: :none),
          result_ids: [w.ids["fin_claim"]],
          vector: HashingEmbedder.vector(question),
          vector_model: deps.embedder.model(deps.scope)
        })
    end

    for mode <- [:popular, :likely_gaps], who <- ["boss", "asker"] do
      {micros, {:ok, result}} =
        :timer.tc(fn -> Explore.run(deps, who, %{mode: mode, limit: 20}) end)

      IO.puts("explore #{mode} as #{who}: #{div(micros, 1000)} ms, #{length(result.items)} items")
      assert div(micros, 1000) < 5_000

      if mode == :popular and who == "asker",
        do: assert(Enum.map(result.items, & &1.question) == [World.question(:pub)])
    end
  end
end
