defmodule Tejente.Knowledge.Postgres.PendingWorkQueriesTest do
  @moduledoc "PF5 (SPRINT-154): the queries on the works table that asking what waits makes in PostgreSQL."
  use ExUnit.Case, async: false

  import Tejente.Knowledge.Test.Contracts.Helpers, only: [handoff: 2, work: 2]

  alias Tejente.Knowledge.Handoffs.Application.Inbox
  alias Tejente.Knowledge.Pending.Application.Query
  alias Tejente.Knowledge.Pending.Application.Sources.Handoff
  alias Tejente.Knowledge.Shared.Application.Context
  alias Tejente.Knowledge.Shared.Infrastructure.Repo
  alias Tejente.Knowledge.Test.Postgres
  alias Tejente.Knowledge.Work.Domain.Work

  @moduletag :postgres

  setup_all do: Postgres.real_connections()

  # the queries on the works that one call makes, and what it answers
  defp work_queries(fun) do
    test = self()
    handler = "work-queries-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler,
      Repo.config()[:telemetry_prefix] ++ [:query],
      fn _, _, %{query: query}, _ ->
        if query =~ "knowledge.work_items", do: send(test, handler)
      end,
      nil
    )

    result = fun.()
    :telemetry.detach(handler)
    {result, drain(handler, 0)}
  end

  defp drain(handler, count) do
    receive do
      ^handler -> drain(handler, count + 1)
    after
      0 -> count
    end
  end

  # `n` handoffs that assign ana a work, every other one held by another key
  defp world(n) do
    w = Postgres.world()
    :ok = w.d.uow.in_area(w.d.scope, "projects", &assign(w, &1, n))
    w
  end

  defp assign(w, tx, n), do: Enum.each(1..n, &assign_one(w, tx, &1))

  defp assign_one(w, tx, i) do
    now = Context.now(w.d)
    at = DateTime.add(now, -3600)
    held = if rem(i, 2) == 1, do: held(at, DateTime.add(now, 3600))
    assignee = %{id: "ana", at: at, by: "marta"}
    item = work("work_#{i}", area: "projects", assignees: [assignee], claim: held)
    :ok = w.d.work.save(tx, item)
    :ok = w.d.handoffs.save(tx, told(i, at, DateTime.add(now, 864_000)))
  end

  defp held(at, expires_at),
    do: %{
      actor_id: "ana",
      key: "other",
      key_id: "k-held",
      offered: false,
      at: at,
      expires_at: expires_at
    }

  defp told(i, at, expires_at) do
    message = %{
      by: "marta",
      key: "muse",
      key_id: "k-muse",
      text: Work.assignment_opening() <> "work_#{i}",
      from_sender?: true,
      at: at
    }

    handoff("handoff_#{i}",
      anchor: %{type: :work, id: "work_#{i}"},
      area: "projects",
      created_at: at,
      expires_at: expires_at,
      messages: [message]
    )
  end

  defp query(w) do
    %Query{
      actor: Context.resolve!(w.d, "ana"),
      key: %{id: "k-other", name: "claude"},
      areas: ~w(regulations projects building-solutions),
      now: Context.now(w.d),
      permissions: [Handoff.permission()]
    }
  end

  test "PF5 the items, the next change and the inbox query the works once, with 2 handoffs as with 20" do
    for n <- [2, 20] do
      w = world(n)
      q = query(w)

      {items, count} = work_queries(fn -> Handoff.items(w.d, q, :all) end)
      assert length(items) == div(n, 2)
      assert count == 1

      {next, count} = work_queries(fn -> Handoff.next_change(w.d, q) end)
      assert DateTime.diff(next, q.now) in 3590..3600
      assert count == 1

      {{:ok, page}, count} =
        work_queries(fn ->
          Inbox.run(w.d, "ana", %{limit: 100}, %{key: "claude", key_id: "k-other"})
        end)

      assert length(page.handoffs) == n
      assert Enum.all?(page.handoffs, & &1.anchor_visible)
      assert count == 1
    end
  end
end
