defmodule Tejente.Knowledge.ContractCoverageTest do
  # CT1 (ADR-095): the contract suite calls every callback of the ports it checks, or says why not.
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Test.Contracts.{Coverage, Exempt}

  @callbacks MapSet.new([{:store, :get}, {:store, :save}, {:store, :list}])
  @called MapSet.new([{:store, :get}, {:store, :save}])
  @list [%{port: :store, funs: [:list], reason: "not yet", pending: "SPRINT-099"}]

  describe "the real suite" do
    test "CT1 every callback of every port is called by the suite or exempt with a reason" do
      assert Coverage.problems(Coverage.callbacks(), Coverage.called(), Exempt.all()) == []
    end

    test "CT1 fails when a callback is no longer called by the suite" do
      called = MapSet.delete(Coverage.called(), {:claims, :save})

      assert Coverage.problems(Coverage.callbacks(), called, Exempt.all()) ==
               ["claims.save is neither called by the contract suite nor exempt"]
    end

    test "CT1 fails on an exempt entry the suite already covers" do
      stale = %{port: :claims, funs: [:save], reason: "stale", pending: nil}

      assert Coverage.problems(Coverage.callbacks(), Coverage.called(), [stale | Exempt.all()]) ==
               [
                 "exempt claims.save is already covered by the suite: remove it from the exempt list"
               ]
    end

    test "CT4 leaves no exempt callback to the trays, work, handoffs, access requests, documents, access control and areas" do
      exempt = Enum.map(Exempt.all(), & &1.port)

      for port <- ~w(trays work handoffs access_requests documents access areas)a do
        refute port in exempt
      end
    end

    test "CT5 leaves no exempt callback to the skills, pointers, workflows, cases and fragments" do
      exempt = Enum.map(Exempt.all(), & &1.port)

      for port <- ~w(skills pointers workflows cases fragments)a do
        refute port in exempt
      end
    end

    test "CT6 leaves no pending entry" do
      assert Exempt.pending() == []
    end

    test "CT4 names the sprint of every pending entry and never of a lasting one" do
      assert Enum.all?(
               Exempt.pending(),
               &(&1.pending in ["SPRINT-077", "SPRINT-078"])
             )

      assert Enum.all?(Exempt.good(), &is_nil(&1.pending))

      assert Exempt.good() |> Enum.map(& &1.port) |> Enum.sort() == [
               :case_opener,
               :closing,
               :destinations,
               # reads that only the database can make: every network, and the rows of its own tables
               :exports,
               :import_data,
               :package_rows
             ]
    end
  end

  describe "the check itself" do
    test "CT1 passes when every callback is called or exempt" do
      assert Coverage.problems(@callbacks, @called, @list) == []
    end

    test "CT1 fails on a callback neither called nor exempt" do
      assert Coverage.problems(@callbacks, @called, []) ==
               ["store.list is neither called by the contract suite nor exempt"]
    end

    test "CT1 fails on an exempt entry that is covered" do
      called = MapSet.put(@called, {:store, :list})

      assert Coverage.problems(@callbacks, called, @list) ==
               [
                 "exempt store.list is already covered by the suite: remove it from the exempt list"
               ]
    end

    test "CT1 fails on an exempt entry of a callback or port that no longer exists" do
      gone = [
        %{port: :store, funs: [:list, :drop], reason: "x", pending: nil},
        %{port: :ghost, funs: [:call], reason: "x", pending: nil}
      ]

      assert Coverage.problems(@callbacks, @called, gone) == [
               "exempt store.drop is not a callback of its port any more",
               "exempt ghost.call is not a callback of its port any more"
             ]
    end

    test "CT1 fails on an exempt entry with no reason" do
      assert Coverage.problems(@callbacks, @called, [%{hd(@list) | reason: " "}]) ==
               ["exempt store has no reason"]
    end

    test "CT1 reads calls made directly and through a variable bound to the port" do
      path = Path.join(System.tmp_dir!(), "coverage_#{System.unique_integer([:positive])}.exs")

      File.write!(path, """
      test "x" do
        a.d.claims.save(tx, 1)
        s = a.d.subscriptions
        s.for_area(scope, "x")
        other.get(1)
      end
      """)

      on_exit(fn -> File.rm(path) end)

      assert Coverage.called([path], [:claims, :subscriptions]) ==
               MapSet.new([{:claims, :save}, {:subscriptions, :for_area}])
    end
  end
end
