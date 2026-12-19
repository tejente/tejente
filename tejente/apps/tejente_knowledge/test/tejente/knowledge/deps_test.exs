defmodule Tejente.Knowledge.DepsTest do
  # Stays synchronous: it writes `:knowledge, :overrides`, which `Deps.default_config/0` reads in every
  # async module that builds in-memory deps.
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Shared.Application.Deps

  # `config :tejente_knowledge, :overrides, a: 1` arrives as a keyword list; both shapes must merge.
  test "the runtime overrides may be a keyword list or a map" do
    previous = Application.get_env(:tejente_knowledge, :overrides)

    on_exit(fn ->
      if previous == nil,
        do: Application.delete_env(:tejente_knowledge, :overrides),
        else: Application.put_env(:tejente_knowledge, :overrides, previous)
    end)

    Application.put_env(:tejente_knowledge, :overrides, claim_questions: 5)
    assert Deps.default_config().claim_questions == 5
    assert Deps.default_config().answer_threshold == 0.5

    assert %{candidate_threshold: 0.5, candidate_margin: 0.05, judge_threshold: 0.8} =
             Deps.default_config()

    Application.put_env(:tejente_knowledge, :overrides, %{
      claim_questions: 6,
      index_aliases: false
    })

    assert %{claim_questions: 6, index_aliases: false} = Deps.default_config()
  end
end
