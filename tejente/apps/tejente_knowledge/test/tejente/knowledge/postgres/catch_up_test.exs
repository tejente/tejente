defmodule Tejente.Knowledge.Postgres.CatchUpTest do
  @moduledoc "CH14, CH16 (SPRINT-146): what `catch_up` owes to real transactions and real queries."
  use ExUnit.Case, async: false

  import Tejente.Knowledge.Test.Contracts.Helpers, only: [claim: 2, dispute: 2, event: 2]

  alias Tejente.Knowledge.History.Application.CatchUp
  alias Tejente.Knowledge.Shared.Domain.SuspicionCause
  alias Tejente.Knowledge.Test.InMemory.Clock
  alias Tejente.Knowledge.Test.Postgres

  @moduletag :postgres

  setup_all do: Postgres.real_connections()

  setup do
    w = Postgres.world(now: ~U[2026-12-10 10:00:00.000Z])
    %{w: w, from: Clock.now(w.d.scope)}
  end

  defp published(id, fields \\ []) do
    claim(
      id,
      Keyword.merge(
        [area: "projects", visibility: "internal", valid_from: ~U[2026-12-11 10:00:00.000Z]],
        fields
      )
    )
  end

  defp save(d, claims),
    do: d.uow.in_area(d.scope, "projects", fn tx -> Enum.each(claims, &d.claims.save(tx, &1)) end)

  defp catch_up(w, cmd) do
    {:ok, result} = CatchUp.run(w.d, "pedro", cmd)
    result
  end

  defp ids(result), do: result |> Map.get(:top, []) |> Enum.map(& &1.id)

  test "CH14 a change whose transaction ends after the answer comes the next time", %{
    w: w,
    from: from
  } do
    Clock.advance_days(w.env, 1)
    test = self()

    writer =
      Task.async(fn ->
        w.d.uow.in_area(w.d.scope, "projects", fn tx ->
          :ok = w.d.claims.save(tx, published("late"))
          send(test, :saved)

          receive do
            :commit -> :ok
          after
            5_000 -> raise "the test never let the transaction end"
          end
        end)
      end)

    assert_receive :saved, 5_000
    # the answer is later than the date of the change, which it cannot see yet
    Clock.set(w.env, DateTime.add(Clock.now(w.d.scope), 2))
    first = catch_up(w, %{since: from})
    assert %{no_changes: true} = first

    send(writer.pid, :commit)
    Task.await(writer)

    assert ids(catch_up(w, %{since: first.next_since})) == ["late"]
  end

  # the queries one call sends, whoever of this process runs them
  defp queries(fun) do
    ref = make_ref()
    test = self()
    repo = Tejente.Knowledge.Shared.Infrastructure.Repo
    event = repo.config()[:telemetry_prefix] ++ [:query]

    :telemetry.attach(
      {__MODULE__, ref},
      event,
      fn _, _, %{query: sql}, _ -> if self() == test, do: send(test, {ref, sql}) end,
      nil
    )

    result = fun.()
    :telemetry.detach({__MODULE__, ref})
    {result, drain(ref, 0)}
  end

  defp drain(ref, n) do
    receive do
      {^ref, _sql} -> drain(ref, n + 1)
    after
      0 -> n
    end
  end

  # one of each thing that asks for something more: a text before, a cause, a dispute, an event
  defp changes(w, prefix, count) do
    d = w.d
    base = for n <- 1..count, do: published("#{prefix}#{n}")
    save(d, base)
    Clock.advance_days(w.env, 1)
    from = Clock.now(d.scope)
    Clock.advance_days(w.env, 1)

    changed =
      for {c, n} <- Enum.with_index(base) do
        case rem(n, 3) do
          0 ->
            %{c | text: "Another text", version: 2}

          1 ->
            cause = SuspicionCause.new("#{prefix}1", :change)
            %{c | state: :suspect, suspicion_causes: [cause]}

          2 ->
            %{c | state: :disputed}
        end
      end

    d.uow.in_area(d.scope, "projects", fn tx ->
      Enum.each(changed, &save_with_event(d, tx, &1))
    end)

    from
  end

  defp save_with_event(d, tx, claim) do
    :ok = d.claims.save(tx, claim)

    happened =
      event("event_#{claim.id}",
        type: "ClaimMarkedSuspect",
        stream: "claim:#{claim.id}",
        area: "projects",
        at: Clock.now(d.scope)
      )

    :ok = d.events.append(tx, [happened])

    if claim.state == :disputed,
      do: :ok = d.disputes.save(tx, dispute("dispute_#{claim.id}", claim: claim.id))
  end

  test "CH16 the queries do not grow with the changes", %{w: w} do
    # of both, the ten of the summary are of one kind
    from = changes(w, "few", 30)
    {few, few_queries} = queries(fn -> catch_up(w, %{since: from}) end)
    assert few.total == 30 and length(few.top) == 10

    from = changes(w, "many", 150)
    {many, many_queries} = queries(fn -> catch_up(w, %{since: from}) end)
    assert many.total == 150 and length(many.top) == 10
    assert many_queries == few_queries
    assert few_queries > 0
  end
end
