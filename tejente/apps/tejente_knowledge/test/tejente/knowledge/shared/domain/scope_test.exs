defmodule Tejente.Knowledge.Shared.Domain.ScopeTest do
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Shared.Domain.{Scope, Tx}

  describe "TN1 every store call carries its network" do
    test "a scope needs a network id" do
      assert %Scope{network_id: "acme"} = Scope.new("acme")
      assert_raise FunctionClauseError, fn -> Scope.new("") end
      # the type checker already rejects a literal nil; an unset variable is nil
      # only at runtime, so the guard itself is checked too
      missing = System.get_env("TEJENTE_TEST_UNSET_NETWORK")
      assert_raise FunctionClauseError, fn -> Scope.new(missing) end
    end

    test "a transaction keeps the network and the areas it locked, in lock order" do
      tx = Tx.new(Scope.new("acme"), ["sales", "regulations", "sales"])
      assert tx.network_id == "acme"
      assert tx.areas == ["regulations", "sales"]
    end

    test "scopes and transactions both tell their network" do
      scope = Scope.new("globex")
      assert Tx.network_id(scope) == "globex"
      assert Tx.network_id(Tx.new(scope, [])) == "globex"
    end
  end
end
