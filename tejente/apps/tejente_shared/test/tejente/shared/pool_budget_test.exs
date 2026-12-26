defmodule Tejente.Shared.PoolBudgetTest do
  use ExUnit.Case, async: true

  alias Tejente.Shared.PoolBudget

  test "without variables: 30 connections split by weight, and a warning that names the variables" do
    assert {:ok, %{budget: 30, pools: pools, warning: warning}} = PoolBudget.read(%{})
    assert pools == [knowledge: 15, accounts: 8, networks: 7]
    assert warning =~ "TEJENTE_DB_MAX_CONNECTIONS"
    assert warning =~ "TEJENTE_POOL_BUDGET"
    assert warning =~ "TEJENTE_DEPLOY_OVERLAP"
  end

  test "a variable that is empty counts as not set" do
    assert {:ok, %{budget: 30}} = PoolBudget.read(%{"TEJENTE_POOL_BUDGET" => " "})
  end

  test "a share larger than the budget is refused, naming the variable" do
    env = %{"TEJENTE_POOL_KNOWLEDGE" => "20", "TEJENTE_POOL_BUDGET" => "10"}
    assert {:error, message} = PoolBudget.read(env)
    assert message =~ "TEJENTE_POOL_KNOWLEDGE=20"
    assert message =~ "TEJENTE_POOL_BUDGET=10"
  end

  test "shares that add up to more than the budget are refused" do
    env = %{
      "TEJENTE_POOL_KNOWLEDGE" => "10",
      "TEJENTE_POOL_ACCOUNTS" => "10",
      "TEJENTE_POOL_NETWORKS" => "11"
    }

    assert {:error, message} = PoolBudget.read(env)
    assert message =~ "TEJENTE_POOL_NETWORKS=11"
  end

  test "the shares not set split what the explicit ones leave" do
    assert {:ok, %{pools: pools}} = PoolBudget.read(%{"TEJENTE_POOL_KNOWLEDGE" => "20"})
    assert pools == [knowledge: 20, accounts: 5, networks: 5]
  end

  test "a budget that leaves a context without connections is refused" do
    env = %{"TEJENTE_POOL_BUDGET" => "10", "TEJENTE_POOL_KNOWLEDGE" => "9"}
    assert {:error, message} = PoolBudget.read(env)
    assert message =~ "TEJENTE_POOL_NETWORKS"
    assert {:error, _} = PoolBudget.read(%{"TEJENTE_POOL_BUDGET" => "2"})
  end

  test "a networks share of 1 is refused, set or derived, naming the variable" do
    for env <- [%{"TEJENTE_POOL_NETWORKS" => "1"}, %{"TEJENTE_POOL_BUDGET" => "4"}] do
      assert {:error, message} = PoolBudget.read(env)
      assert message =~ "TEJENTE_POOL_NETWORKS needs at least 2 connections, got 1"
    end

    assert {:ok, %{pools: pools}} = PoolBudget.read(%{"TEJENTE_POOL_NETWORKS" => "2"})
    assert pools[:networks] == 2

    assert_raise ArgumentError, ~r/TEJENTE_POOL_NETWORKS/, fn -> PoolBudget.test_pools(14) end
    assert PoolBudget.test_pools(16)[:networks] == 2
  end

  test "TN14 a knowledge share of 1 is refused, naming the variable" do
    assert {:error, message} = PoolBudget.read(%{"TEJENTE_POOL_KNOWLEDGE" => "1"})
    assert message =~ "TEJENTE_POOL_KNOWLEDGE needs at least 2 connections, got 1"
    assert {:ok, %{pools: pools}} = PoolBudget.read(%{"TEJENTE_POOL_KNOWLEDGE" => "2"})
    assert pools[:knowledge] == 2
  end

  test "a value that is not a whole positive number is refused, naming the variable" do
    for {name, value} <- [
          {"TEJENTE_POOL_BUDGET", "0"},
          {"TEJENTE_POOL_ACCOUNTS", "ten"},
          {"TEJENTE_DEPLOY_OVERLAP", "-1"},
          {"TEJENTE_DB_MAX_CONNECTIONS", "1.5"}
        ] do
      assert {:error, message} = PoolBudget.read(%{name => value})
      assert message =~ name
    end
  end

  test "with the server's max_connections the peak of a deploy has to fit" do
    assert {:ok, %{warning: nil}} = PoolBudget.read(%{"TEJENTE_DB_MAX_CONNECTIONS" => "60"})

    assert {:error, message} = PoolBudget.read(%{"TEJENTE_DB_MAX_CONNECTIONS" => "59"})
    assert message =~ "TEJENTE_DB_MAX_CONNECTIONS=59"
    assert message =~ "TEJENTE_DEPLOY_OVERLAP=1"

    env = %{"TEJENTE_DB_MAX_CONNECTIONS" => "59", "TEJENTE_DEPLOY_OVERLAP" => "0"}
    assert {:ok, _} = PoolBudget.read(env)
  end

  test "the test pools come from the same weights and fit two processes in the server" do
    assert PoolBudget.test_pools(100) == [knowledge: 20, accounts: 10, networks: 10, event_bus: 5]
    assert PoolBudget.test_pools(300) == PoolBudget.test_pools(100)

    total = PoolBudget.test_pools(60) |> Keyword.values() |> Enum.sum()
    assert total == 30
  end

  test "the test processes that fit at once never pass the server's max_connections" do
    assert PoolBudget.test_partitions(100) == 2
    assert PoolBudget.test_partitions(300) == 6

    for max <- [16, 60, 100, 300] do
      total = PoolBudget.test_pools(max) |> Keyword.values() |> Enum.sum()
      assert PoolBudget.test_partitions(max) * total <= max
    end
  end
end
