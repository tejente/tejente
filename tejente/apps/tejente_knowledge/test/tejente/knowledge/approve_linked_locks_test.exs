defmodule Tejente.Knowledge.ApproveLinkedLocksTest do
  # SPRINT-153: approving takes the locks of what the links it creates reach.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture, only: [req: 0]

  alias Tejente.Knowledge.Claims.Application.Propose
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory.UnitOfWork
  alias Tejente.Knowledge.Test.LinkedImportWorld, as: World

  # the fixing already active and, in `projects`, a claim that uses it
  defp world do
    w = Fixture.setup(areas: World.areas())
    ids = World.build(w)
    World.approve!(w, ids.from)
    {w, Map.put(ids, :dep, World.dependent(w, ids.from))}
  end

  # the lock requests of `fun`, each as a sorted list
  defp locks(w, fun) do
    UnitOfWork.record_locks(w.env)
    result = fun.()
    {result, Enum.map(UnitOfWork.locks(w.env), &Enum.sort(Enum.uniq(&1)))}
  end

  defp doubted?(w, ids, keys) do
    assert [_] = World.edges(w, ids.from) |> Enum.filter(&(&1.node == ids.to))

    for key <- keys,
        do: assert(World.suspect_of?(w, ids[key], ids.norm), "#{key} is not suspect")
  end

  describe "the locks of the links of an approval" do
    test "DE34 the doubt reaches the other end of the import and its dependent at the first try" do
      {w, ids} = world()

      {result, locks} = locks(w, fn -> World.approval(w, ids.to) end)

      assert result.ok, inspect(result)
      assert locks == [["building-solutions", "projects"]]
      doubted?(w, ids, [:from, :to, :dep])
    end

    test "DE34 the area of an end that was moved away is held when it is saved" do
      {w, ids} = world()
      World.move!(w, ids.from, "site")

      {result, locks} = locks(w, fn -> World.approval(w, ids.to) end)

      assert result.ok, inspect(result)
      assert locks == [["building-solutions", "projects", "site"]]
      doubted?(w, ids, [:from, :dep])
    end

    test "DE34 an end moved between the look and the locks starts again with its new area" do
      {w, ids} = world()

      UnitOfWork.before_next_lock(w.env, fn ->
        World.move!(w, ids.from, "site")
        UnitOfWork.record_locks(w.env)
      end)

      result = World.approval(w, ids.to)

      assert result.ok, inspect(result)
      assert "site" in List.last(UnitOfWork.locks(w.env))
      doubted?(w, ids, [:from, :dep])
    end

    test "DE34 an end published between the look and the locks starts again with its area" do
      w = Fixture.setup(areas: World.areas())
      ids = World.build(w)
      from = World.claim(w, ids.from)
      :ok = w.d.claims.save(Fixture.tx(w.d), %{from | area: "site", owner: "role:partner"})

      UnitOfWork.before_next_lock(w.env, fn ->
        World.approve!(w, ids.from, "marta")
        UnitOfWork.record_locks(w.env)
      end)

      result = World.approval(w, ids.to)

      assert result.ok, inspect(result)
      assert "site" in List.last(UnitOfWork.locks(w.env))
      doubted?(w, ids, [:from])
    end

    test "DE34 what already depends on the proposal is locked for the doubt it takes" do
      w = Fixture.setup(areas: World.areas())
      ids = World.build(w)
      proposal = World.claim(w, ids.to)
      # no import: only the pending link to the norm in doubt
      :ok = w.d.claims.save(Fixture.tx(w.d), %{proposal | import: nil})
      # `link` refuses a `depends_on` on a proposal: the edge goes straight to the graph
      dep = Fixture.active_claim(w, area: "projects", text: "The canopy waits for the wool.")
      :ok = Fixture.link(w, dep, ids.to)

      {result, locks} = locks(w, fn -> World.approval(w, ids.to) end)

      assert result.ok, inspect(result)
      assert locks == [["building-solutions", "projects"]]
      assert World.suspect_of?(w, dep, ids.norm)
    end

    test "DE34 a claim with no link of its import to create takes the locks of its area alone" do
      w = Fixture.setup(areas: World.areas())
      ids = World.build(w)
      World.approve!(w, ids.from)
      World.dependent(w, ids.from)

      other = Fixture.cmd(area: "building-solutions", text: "Balconies take steel rails.")
      {:ok, %{claim_id: plain}} = Propose.run(w.d, "pedro", other)

      {result, locks} = locks(w, fn -> World.approval(w, plain) end)
      assert result.ok
      assert locks == [["building-solutions"]]

      # of an import whose links are not about it
      {:ok, %{claim_id: apart}} =
        Propose.run(
          w.d,
          "pedro",
          Fixture.cmd(area: "building-solutions", text: "Doors are oak."),
          %{
            import: %{job: ids.job, ref: "none"}
          }
        )

      {result, locks} = locks(w, fn -> World.approval(w, apart) end)
      assert result.ok
      assert locks == [["building-solutions"]]
    end

    test "DE34 a claim published by propose takes the locks of its links too" do
      {w, ids} = world()
      ref = World.claim(w, ids.to).import.ref

      cmd = %{
        request_id: req(),
        type: :new,
        area: "projects",
        text: "The canopy wool is 6 cm thick.",
        source: %{location: World.location(), excerpt: "6 cm"}
      }

      opts = %{
        pending_links: [%{to: ids.norm, type: :depends_on}],
        import: %{job: ids.job, ref: ref}
      }

      {result, locks} = locks(w, fn -> Propose.run(w.d, "marta", cmd, opts) end)

      assert {:ok, %{status: :published}} = result
      assert locks == [["building-solutions", "projects"]]
      assert World.suspect_of?(w, ids.from, ids.norm)
    end
  end
end
