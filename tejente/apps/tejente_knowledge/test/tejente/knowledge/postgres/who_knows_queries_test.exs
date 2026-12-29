defmodule Tejente.Knowledge.Postgres.WhoKnowsQueriesTest do
  @moduledoc "WN15, GA12 (SPRINT-147): what who_knows and a page of the review read in PostgreSQL."
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Claims.Application.Propose
  alias Tejente.Knowledge.Entities.Application.{Create, DeclareType}
  alias Tejente.Knowledge.Gaps.Application.ReportGap
  alias Tejente.Knowledge.Search.Application.{Explore, WhoKnows}
  alias Tejente.Knowledge.Shared.Infrastructure.Repo
  alias Tejente.Knowledge.Test.Postgres

  import Tejente.Knowledge.Test.Fixture, only: [req: 0, cmd: 1]

  @moduletag :postgres

  setup_all do: Postgres.real_connections()

  setup do: {:ok, w: Postgres.world()}

  # the queries one call makes, and what it answers
  defp queries(fun) do
    test = self()
    handler = "queries-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler,
      Repo.config()[:telemetry_prefix] ++ [:query],
      fn _, _, %{query: query}, _ -> send(test, {handler, query}) end,
      nil
    )

    {:ok, result} = fun.()
    :telemetry.detach(handler)
    {result, drain(handler, [])}
  end

  defp drain(handler, acc) do
    receive do
      {^handler, query} -> drain(handler, [query | acc])
    after
      0 -> acc
    end
  end

  defp report(w, n) do
    {:ok, _} =
      ReportGap.run(w.d, "pedro", %{
        request_id: req(),
        question: "Which #{Enum.at(words(), n)} do we use in the #{Enum.at(words(), n)} works?",
        suggested_area: "building-solutions",
        context: "reason #{n}",
        may_know: ["marta"]
      })
  end

  defp words,
    do: ~w(crane scaffold mortar gutter lintel plinth joist rafter truss screed flashing parapet)

  test "GA12 the queries of a page of the review do not grow with its gaps", %{w: w} do
    review = fn ->
      with {:ok, %{review: review}} <- Explore.run(w.d, "ana", %{mode: :to_review, limit: 20}),
           do: {:ok, review}
    end

    report(w, 0)
    report(w, 1)
    {two, of_two} = queries(review)
    for n <- 2..9, do: report(w, n)
    {ten, of_ten} = queries(review)

    assert length(two.gaps) == 2
    assert length(ten.gaps) == 10
    assert Enum.all?(ten.gaps, &(&1.contexts != [] and &1.may_know == ["marta"]))
    assert of_two != []
    assert length(of_ten) == length(of_two)
  end

  defp publish(w, author, text) do
    {:ok, %{claim_id: id}} =
      Propose.run(w.d, author, cmd(%{area: "projects", text: text}), %{})

    id
  end

  defp entity(w, n) do
    {:ok, _} =
      Create.run(w.d, "marta", %{
        request_id: req(),
        area: "projects",
        type: "system",
        name: "Desk#{n}",
        responsible: "ana"
      })
  end

  test "WN15 the queries of who_knows do not grow with claims, people or entities", %{w: w} do
    {:ok, _} =
      DeclareType.run(w.d, "marta", %{
        request_id: req(),
        area: "projects",
        name: "system",
        kind: :generic
      })

    ask = fn ->
      WhoKnows.run(w.d, "eva", %{
        question: "Who handles a building permit at Desk1 Desk2 Desk3 in Alicante?"
      })
    end

    entity(w, 1)
    publish(w, "pedro", "A building permit in Alicante takes three months at Desk1.")
    {one, of_one} = queries(ask)

    entity(w, 2)
    entity(w, 3)

    for {author, n} <- Enum.with_index(~w(pedro marta luis rosa pedro marta luis rosa), 1),
        do: publish(w, author, "A building permit in Alicante takes #{n} months at Desk#{n}.")

    {many, of_many} = queries(ask)

    assert length(one.people) == 2
    assert length(many.people) >= 3
    assert of_one != []
    assert length(of_many) == length(of_one)
  end
end
