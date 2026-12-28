defmodule Tejente.Knowledge.Postgres.WorkDependsTest do
  # WK31, WK35, WK36, WK39 (SPRINT-144) on PostgreSQL, with real connections: closings, changes and the periodic
  # process at once, the reads of a listing, a work of an earlier release and what one network reads of another.
  use ExUnit.Case, async: false

  import Tejente.Knowledge.Test.Fixture, only: [req: 0]

  alias Tejente.Knowledge.Pending.Application.{ApplyChanges, Pending, Sources}
  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.Repo
  alias Tejente.Knowledge.Test.Postgres

  alias Tejente.Knowledge.Work.Application.{
    Close,
    Create,
    Get,
    NotifyDependencies,
    Search,
    Update
  }

  @moduletag :postgres
  # each scenario runs several times: an interleaving that loses shows up
  @rounds 6

  setup_all do: Postgres.real_connections()
  setup do: %{d: Postgres.world().d}

  defp work!(d, title, fields \\ %{}) do
    cmd = Map.merge(%{request_id: req(), area: "projects", title: title}, fields)
    {:ok, %{work_id: id}} = Create.run(d, "pedro", cmd)
    id
  end

  defp close(d, id),
    do: Close.run(d, "pedro", %{request_id: req(), id: id, outcome: :done, reason: "Hecho"})

  defp update(d, id, fields),
    do: Update.run(d, "pedro", Map.merge(%{request_id: req(), id: id}, fields))

  # ana's work waits for two works of different areas
  defp two_areas(d) do
    a = work!(d, "A")
    b = work!(d, "B", %{area: "building-solutions"})
    id = work!(d, "C", %{assignees: ["ana"], depends_on: [a, b]})
    %{id: id, a: a, b: b}
  end

  defp at_once(funs) do
    funs
    |> Enum.map(fn fun ->
      Task.async(fn ->
        receive do: (:go -> fun.())
      end)
    end)
    |> tap(fn tasks -> Enum.each(tasks, &send(&1.pid, :go)) end)
    |> Task.await_many(30_000)
  end

  defp told(d, id) do
    for h <- d.handoffs.list(d.scope),
        h.anchor == %{type: :work, id: id},
        String.starts_with?(hd(h.messages).text, "Ya puedes empezar"),
        do: h.to
  end

  defp unblocked(d, id) do
    for %{event: %{type: "WorkUnblocked"} = e} <- d.events.read_after(d.scope, 0, 1000),
        e.stream == "work:#{id}",
        do: e
  end

  defp once!(d, id) do
    assert told(d, id) == ["ana"]
    assert length(unblocked(d, id)) == 1
    assert {:ok, %{told: []}} = NotifyDependencies.run(d)
    assert told(d, id) == ["ana"]
  end

  test "WK35 two dependencies of two areas closed at once give one handoff", %{d: d} do
    for _ <- 1..@rounds do
      %{id: id, a: a, b: b} = two_areas(d)
      assert [{:ok, _}, {:ok, _}] = at_once([fn -> close(d, a) end, fn -> close(d, b) end])
      once!(d, id)
    end
  end

  test "WK35 closing one while the other is taken off gives one handoff", %{d: d} do
    for _ <- 1..@rounds do
      %{id: id, a: a, b: b} = two_areas(d)

      assert [{:ok, _}, {:ok, _}] =
               at_once([
                 fn -> close(d, a) end,
                 fn -> update(d, id, %{remove_depends_on: [b]}) end
               ])

      # pedro took one off, and ana is told
      once!(d, id)
    end
  end

  test "WK35 closing the last while another is added tells once for each time it got free", %{
    d: d
  } do
    for _ <- 1..@rounds do
      a = work!(d, "A")
      more = work!(d, "M", %{area: "building-solutions"})
      id = work!(d, "C", %{assignees: ["ana"], depends_on: [a]})

      assert [{:ok, _}, {:ok, _}] =
               at_once([
                 fn -> close(d, a) end,
                 fn -> update(d, id, %{add_depends_on: [more]}) end
               ])

      before = length(told(d, id))
      assert before in [0, 1]
      assert {:ok, _} = close(d, more)
      assert length(told(d, id)) == before + 1
      assert length(unblocked(d, id)) == before + 1
      assert {:ok, %{told: []}} = NotifyDependencies.run(d)
    end
  end

  test "WK33 a work started while the last dependency is closed stays in one state", %{d: d} do
    for anyway <- List.duplicate([true, false], @rounds) |> List.flatten() do
      a = work!(d, "A")
      id = work!(d, "C", %{assignees: ["ana"], depends_on: [a]})
      start = %{request_id: req(), id: id, state: :in_progress, start_anyway: anyway}

      [closed, started] =
        at_once([
          fn -> close(d, a) end,
          fn -> Update.run(d, "ana", start, %{key: "agent-a", key_id: "k", available: ["k"]}) end
        ])

      assert {:ok, _} = closed
      assert length(told(d, id)) <= 1
      {:ok, work} = Get.run(d, "ana", %{id: id})

      case started do
        {:ok, _} -> assert work.state == :in_progress
        {:error, %{code: :work_waiting}} -> assert work.state == :open and told(d, id) == ["ana"]
      end

      assert {:ok, %{told: []}} = NotifyDependencies.run(d)
    end
  end

  test "WK31 two changes at once that would close a circle leave only one", %{d: d} do
    for _ <- 1..@rounds do
      a = work!(d, "A")
      b = work!(d, "B", %{area: "building-solutions"})

      results =
        at_once([
          fn -> update(d, a, %{add_depends_on: [b]}) end,
          fn -> update(d, b, %{add_depends_on: [a]}) end
        ])

      assert [{:error, %{code: :dependency_circle}}, {:ok, _}] =
               Enum.sort_by(results, &elem(&1, 0))
    end
  end

  test "WK31 a circle of three closed at once by two of them is refused", %{d: d} do
    for _ <- 1..@rounds do
      a = work!(d, "A")
      b = work!(d, "B", %{area: "building-solutions"})
      c = work!(d, "C", %{depends_on: [a]})

      results =
        at_once([
          fn -> update(d, b, %{add_depends_on: [c]}) end,
          fn -> update(d, a, %{add_depends_on: [b]}) end
        ])

      assert Enum.count(results, &match?({:ok, _}, &1)) == 1
    end
  end

  test "WK36 two servers running the periodic process at once tell once", %{d: d} do
    for _ <- 1..@rounds do
      a = work!(d, "A")
      id = work!(d, "C", %{assignees: ["ana"], depends_on: [a]})
      cut(d, a, "done")

      assert [{:ok, _}, {:ok, _}] =
               at_once([fn -> NotifyDependencies.run(d) end, fn -> NotifyDependencies.run(d) end])

      once!(d, id)
    end
  end

  # the work closed with nothing done after it, as when the process stops
  defp cut(d, id, state) do
    work = d.work.get(d.scope, id)

    d.uow.in_area(d.scope, work.area, fn tx ->
      :ok = d.work.save(tx, %{work | state: String.to_existing_atom(state)})
    end)
  end

  test "WK36 the periodic process takes a bounded number of works, and the rest the next time", %{
    d: d
  } do
    a = work!(d, "A")
    for n <- 1..101, do: work!(d, "W#{n}", %{assignees: ["ana"], depends_on: [a]})
    cut(d, a, "done")

    assert length(d.dependencies.due(d.scope, 100)) == 100
    assert {:ok, %{told: told}} = NotifyDependencies.run(d)
    assert length(told) <= 100
  end

  defp queries(fun) do
    handler = make_ref()
    test = self()

    :telemetry.attach(
      handler,
      Repo.config()[:telemetry_prefix] ++ [:query],
      fn _, _, _, _ -> if self() == test, do: send(test, handler) end,
      nil
    )

    result = fun.()
    :telemetry.detach(handler)
    {result, count(handler, 0)}
  end

  defp count(handler, n) do
    receive do
      ^handler -> count(handler, n + 1)
    after
      0 -> n
    end
  end

  test "WK30 listing 100 waiting works makes the queries of listing 10", %{d: d} do
    a = work!(d, "A")
    b = work!(d, "B", %{area: "building-solutions"})
    for n <- 1..100, do: work!(d, "W#{n}", %{depends_on: [a, b]})

    for filter <- [%{}, %{waiting: true}] do
      search = &Search.run(d, "pedro", Map.merge(%{limit: &1}, filter))
      {{:ok, %{works: ten}}, few} = queries(fn -> search.(10) end)
      {{:ok, %{works: all}}, many} = queries(fn -> search.(100) end)
      assert {length(ten), length(all)} == {10, 100}
      assert many == few, "#{few} queries for 10 works and #{many} for 100"
    end
  end

  defp pending(d) do
    key = %{key: "agent-a", key_id: "k-a", available: ["k-a"]}
    Pending.run(d, "ana", %{limit: 100}, Map.put(key, :permissions, permissions()))
  end

  defp permissions, do: Enum.map(Sources.all(), & &1.permission())

  defp work_items({:ok, %{groups: groups}}),
    do: for(group <- groups, %{type: :work, id: id} <- group.items, do: id)

  # 5 works waiting and 5 free, then ten times as many
  defp pending_queries(d, prepare) do
    a = work!(d, "A")
    more = fn n -> for i <- 1..n, do: waiting_and_free(d, a, "#{n}-#{i}") end

    measure = fn ->
      prepare.()
      {answer, queries} = queries(fn -> pending(d) end)
      {length(work_items(answer)), queries}
    end

    more.(5)
    few = measure.()
    more.(45)
    {few, measure.()}
  end

  # ana's own: nobody is told of an assignment to oneself, so no handoff comes with them (the handoffs of
  # `pending` are read one by one whatever they are about)
  defp waiting_and_free(d, a, n) do
    for {title, waits} <- [{"W#{n}", [a]}, {"F#{n}", []}] do
      cmd = %{request_id: req(), area: "projects", title: title, assignees: ["ana"]}
      {:ok, _} = Create.run(d, "ana", Map.put(cmd, :depends_on, waits))
    end
  end

  test "WK34 the queries of a live pending do not grow with the works", %{d: d} do
    {{5, few}, {50, many}} = pending_queries(%{d | trays: nil}, fn -> :ok end)
    assert many == few, "#{few} queries with 10 works and #{many} with 100"
  end

  test "WK34 the queries of a prepared pending do not grow with the works", %{d: d} do
    prepare = fn ->
      {:ok, _} = pending(d)
      {:ok, %{failed: []}} = ApplyChanges.run(d)
    end

    {{5, few}, {50, many}} = pending_queries(d, prepare)
    assert many == few, "#{few} queries with 10 works and #{many} with 100"
  end

  # `data` as `EctoWorkStore` writes a work: nothing of it says what it waits for
  test "WK39 the stored work says nothing of its dependencies, and one stored before has none", %{
    d: d
  } do
    a = work!(d, "A")
    id = work!(d, "C", %{depends_on: [a]})

    %{rows: [[data]]} =
      Repo.query!("SELECT data::text FROM knowledge.work_items WHERE id = $1", [id])

    refute data =~ "depend"
    refute data =~ ~s|"#{a}"|

    Repo.query!("DELETE FROM knowledge.work_dependencies")

    assert {:ok, %{waiting: false, depends_on: [], dependents: []}} =
             Get.run(d, "pedro", %{id: id})
  end

  test "WK39 another network neither reads the dependencies nor changes them", %{d: d} do
    a = work!(d, "A")
    id = work!(d, "C", %{depends_on: [a]})

    assert d.dependencies.of_works(Scope.new("globex"), [id]) == []
    assert d.dependencies.dependents(Scope.new("globex"), a) == []
    assert d.dependencies.reachable(Scope.new("globex"), [id]) == []

    # row level security, whatever the SQL says
    {:ok, rows} =
      Repo.transaction(fn ->
        Repo.query!(
          "SELECT set_config('app.network_id', 'globex', true), set_config('role', 'tejente_app', true)"
        )

        rows = Repo.query!("SELECT id FROM knowledge.work_dependencies").rows
        updated = Repo.query!("UPDATE knowledge.work_dependencies SET owes_free = false").num_rows
        Repo.query!("SELECT set_config('role', 'none', true)")
        {rows, updated}
      end)

    assert rows == {[], 0}
    assert [%{owes_free: true}] = d.dependencies.of_works(d.scope, [id])
  end
end
