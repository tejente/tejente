defmodule Tejente.Knowledge.Postgres.PendingCountQueriesTest do
  @moduledoc """
  PF29 (SPRINT-161): what the counter of the menu (`list_pending` with `count_only`) reads. It is asked on
  every screen, so it loads no text a proposal is about and walks no graph.
  """
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Claims.Application.Propose
  alias Tejente.Knowledge.Disputes.Application.Dispute
  alias Tejente.Knowledge.Gaps.Application.ReportGap
  alias Tejente.Knowledge.Graph.Application.Link
  alias Tejente.Knowledge.Search.Application.ListPending
  alias Tejente.Knowledge.Test.{Postgres, QueryCount}

  import Tejente.Knowledge.Test.Fixture, only: [req: 0, cmd: 1, active_claim: 2]

  @moduletag :postgres

  setup_all do: Postgres.real_connections()

  defp words,
    do: ~w(crane scaffold mortar gutter lintel plinth joist rafter truss screed flashing parapet)

  # one change to an active claim others depend on, one new proposal, one dispute and one gap
  defp item(w, n) do
    word = Enum.at(words(), n)

    about =
      active_claim(w, area: "building-solutions", text: "The #{word} is stored in the yard.")

    other =
      active_claim(w, area: "building-solutions", text: "The #{word} is checked each Monday.")

    {:ok, _} =
      Link.run(w.d, "ana", %{request_id: req(), from: other, to: about, type: :depends_on})

    for fields <- [
          %{area: "building-solutions", text: "The #{word} is stored in the shed.", about: about},
          %{area: "building-solutions", text: "The #{word} is painted yellow."}
        ],
        do: {:ok, _} = Propose.run(w.d, "pedro", cmd(fields), %{})

    {:ok, _} =
      Dispute.run(w.d, "pedro", %{request_id: req(), id: other, type: :doubtful, reason: "Old."})

    {:ok, _} =
      ReportGap.run(w.d, "pedro", %{
        request_id: req(),
        question: "Who repairs the #{word}?",
        suggested_area: "building-solutions"
      })
  end

  defp count(w, actor) do
    {{:ok, result}, statements} =
      QueryCount.count(fn -> ListPending.run(w.d, actor, %{count_only: true}) end,
        repos: [:knowledge]
      )

    {result.total, statements}
  end

  test "PF29 the counter reads as much for two changes as for twelve, and no text or link" do
    w = Postgres.world()
    for n <- 0..1, do: item(w, n)
    {_, small} = count(w, "ana")
    for n <- 2..11, do: item(w, n)
    {total, large} = count(w, "ana")

    {:ok, %{counts: counts}} = ListPending.run(w.d, "ana", %{limit: 20})
    assert counts.proposals >= 12 and counts.disputes == 12
    assert total >= 36
    assert QueryCount.numbers(large) == QueryCount.numbers(small)
    sent = Enum.map(large, & &1.sql)
    refute Enum.any?(sent, &(&1 =~ "knowledge.edges"))
    refute Enum.any?(sent, &(&1 =~ ~r/FROM knowledge\.claims\s+WHERE network_id = \$1 AND id/))

    for actor <- ~w(marta pedro ana luis) do
      {:ok, listed} = ListPending.run(w.d, actor, %{limit: 20})
      assert {actor, elem(count(w, actor), 0)} == {actor, listed.total}
    end
  end
end
