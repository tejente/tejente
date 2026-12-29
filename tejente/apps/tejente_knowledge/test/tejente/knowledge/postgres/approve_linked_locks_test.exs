defmodule Tejente.Knowledge.Postgres.ApproveLinkedLocksTest do
  # PostgreSQL only (SPRINT-153): the locks of the links of an approval, with real transactions.
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Shared.Infrastructure.EctoUnitOfWork
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.LinkedImportWorld, as: World
  alias Tejente.Knowledge.Test.Postgres

  @moduletag :postgres

  defmodule HeldUow do
    @moduledoc false
    # The real unit of work, which keeps its locks, with the work done, until `:go` or `@wait` ms.
    @wait 1_000

    def in_area(scope, area, work), do: in_areas(scope, [area], work)

    def in_areas(scope, areas, work) do
      EctoUnitOfWork.in_areas(scope, areas, fn tx ->
        result = work.(tx)
        send(Process.get({__MODULE__, :test}), :holding)

        receive do
          :go -> result
        after
          @wait -> result
        end
      end)
    end
  end

  setup_all do: Postgres.real_connections()

  setup do
    w = Postgres.world(areas: World.areas())
    %{w: w, ids: World.build(w)}
  end

  defp linked_once(w, ids) do
    assert [_] = World.edges(w, ids.from) |> Enum.filter(&(&1.node == ids.to))

    events = w.d.events.read(w.d.scope, %{}) |> Enum.filter(&(&1.type == "LinkCreated"))
    assert Enum.count(events, &(&1.data.from == ids.from and &1.data.to == ids.to)) == 1
    assert World.suspect_of?(w, ids.from, ids.norm)
  end

  test "DE34 the doubt reaches the other end and its dependent at the first try", %{
    w: w,
    ids: ids
  } do
    World.approve!(w, ids.from)
    dep = World.dependent(w, ids.from)

    World.approve!(w, ids.to)

    linked_once(w, ids)
    assert World.suspect_of?(w, dep, ids.norm)
  end

  test "DE34 an end moved to another area is saved under its lock", %{w: w, ids: ids} do
    World.approve!(w, ids.from)
    dep = World.dependent(w, ids.from)
    World.move!(w, ids.from, "site")

    World.approve!(w, ids.to)

    linked_once(w, ids)
    assert World.claim(w, ids.from).area == "site"
    assert World.suspect_of?(w, dep, ids.norm)
  end

  # the two ends in areas of their own, so nothing but the import makes one wait for the other
  defp apart(w, ids) do
    from = World.claim(w, ids.from)
    :ok = w.d.claims.save(Fixture.tx(w.d), %{from | area: "site", owner: "role:partner"})
    %{ids.from => "marta", ids.to => "ana"}
  end

  for {first, second} <- [from: :to, to: :from] do
    test "DE34 both ends approved at once, `#{first}` first, give the link once", %{
      w: w,
      ids: ids
    } do
      owners = apart(w, ids)
      {first, second} = {unquote(first), unquote(second)}
      test = self()

      held =
        Task.async(fn ->
          Process.put({HeldUow, :test}, test)
          World.approval(put_in(w.d.uow, HeldUow), ids[first], owners[ids[first]])
        end)

      assert_receive :holding, 5_000
      other = Task.async(fn -> World.approval(w, ids[second], owners[ids[second]]) end)
      # it waits for the locks of the first; without them it would be over by now
      early = Task.yield(other, 500)
      send(held.pid, :go)

      assert %{ok: true} = Task.await(held)
      assert %{ok: true} = if(early, do: elem(early, 1), else: Task.await(other))
      linked_once(w, ids)
    end
  end

  test "DE34 both ends approved at the same time never deadlock", %{w: w, ids: ids} do
    owners = apart(w, ids)

    results =
      [ids.from, ids.to]
      |> Enum.map(&Task.async(fn -> World.approval(w, &1, owners[&1]) end))
      |> Task.await_many(20_000)

    assert Enum.all?(results, & &1.ok), inspect(results)
    linked_once(w, ids)
  end
end
