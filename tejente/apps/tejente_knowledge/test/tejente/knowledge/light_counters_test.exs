defmodule Tejente.Knowledge.LightCountersTest do
  # PF1: the counters read at every change of a network say what the lists say, without loading them.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Contracts.Helpers, only: [claim: 2, dispute: 2, gap: 2, work: 2]
  import Tejente.Knowledge.Test.Fixture, except: [claim: 2]

  alias Tejente.Knowledge.Search.Application.ListPending
  alias Tejente.Knowledge.Shared.Application.{Context, ReviewQueue}
  alias Tejente.Knowledge.Work.Application.{CountStanding, Search}

  # Reads many claims at once and has no `get/2`: reading them one by one fails.
  defmodule ManyAtOnce do
    defdelegate get_many(reader, ids), to: Tejente.Knowledge.Test.InMemory.ClaimStore
  end

  defp save(w, store, items) do
    w.d.uow.in_area(w.d.scope, "regulations", fn tx ->
      for item <- items, do: :ok = Map.fetch!(w.d, store).save(tx, item)
    end)
  end

  test "PF1 the work counter is the total of the search, area by area the member sees" do
    w = setup()

    save(w, :work, [
      work("work_1", area: "projects"),
      work("work_2", area: "projects", state: :blocked),
      work("work_3", area: "projects", state: :done),
      work("work_4", area: "regulations", state: :in_progress)
    ])

    for actor <- ~w(marta luis pedro) do
      {:ok, %{total: total}} =
        Search.run(w.d, actor, %{states: [:open, :in_progress, :blocked], limit: 1})

      assert CountStanding.run(w.d, actor) == {:ok, total}
    end

    assert CountStanding.run(w.d, "marta") == {:ok, 3}
    assert {:error, %{code: _}} = CountStanding.run(w.d, "nobody")
  end

  test "PF1 the claims near their end are the same with the limit of the warning included" do
    w = setup()
    now = Context.now(w.d)
    warning = Tejente.Knowledge.Shared.Domain.IsoDuration.new!(w.d.config.expiry_warning)
    limit = Tejente.Knowledge.Shared.Domain.IsoDuration.add(now, warning)
    owned = [area: "regulations", owner: "role:technical-architect"]

    save(w, :claims, [
      claim("claim_1", [valid_until: limit] ++ owned),
      claim("claim_2", [valid_until: DateTime.add(limit, 1, :microsecond)] ++ owned),
      claim("claim_3", [state: :expired] ++ owned),
      claim("claim_4", owned)
    ])

    save(w, :gaps, [gap("gap_1", []), gap("gap_2", state: :predicted, kind: :predicted)])

    {:ok, %{items: items}} = ListPending.run(w.d, "luis", %{})
    {:ok, counter} = ListPending.run(w.d, "luis", %{count_only: true})

    assert items |> Enum.map(& &1.id) |> Enum.sort() == ~w(claim_1 claim_3 gap_1 gap_2)
    assert counter.total == 4
    assert counter.counts == %{proposals: 0, disputes: 0, gaps: 2, expiry: 2}
  end

  test "PF1 a gap shown in the list still says its possible answer" do
    w = setup()
    text = "Rock wool of 80 mm on the ventilated facade"
    [vector] = Context.embed!(w.d, [text], :query)
    id = active_claim(w, area: "regulations", text: text)

    save(w, :gaps, [
      gap("gap_1", question: text, vector: vector, vector_model: w.d.embedder.model(w.d.scope))
    ])

    {:ok, %{items: items}} = ListPending.run(w.d, "luis", %{type: :gap})
    assert [%{possible_answer: %{claim_id: ^id}}] = for(%{id: "gap_1", view: v} <- items, do: v)
  end

  test "PF2 the claims in dispute are read at once, and only those the member sees in the areas asked" do
    w = setup()

    save(w, :claims, [
      claim("claim_1", state: :disputed),
      claim("claim_2", state: :disputed, area: "projects"),
      claim("claim_3", state: :disputed, visibility: "role:partner")
    ])

    save(w, :disputes, [
      dispute("d_1", claim: "claim_1"),
      dispute("d_2", claim: "claim_2"),
      dispute("d_3", claim: "claim_3"),
      dispute("d_4", claim: "gone"),
      dispute("d_5", claim: "claim_1", open: false),
      dispute("d_6", claim: "claim_1", escalates_at: ~U[2020-01-01 00:00:00.000000Z])
    ])

    disputes = fn actor ->
      d = %{w.d | claims: ManyAtOnce}
      found = ReviewQueue.open_disputes(d, Context.resolve!(w.d, actor), ["regulations"])
      for {x, c} <- found, do: {x.id, c.id}
    end

    assert disputes.("luis") == [{"d_1", "claim_1"}, {"d_3", "claim_3"}, {"d_6", "claim_1"}]
    assert disputes.("pedro") == [{"d_1", "claim_1"}, {"d_6", "claim_1"}]
  end
end
