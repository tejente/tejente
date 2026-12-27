defmodule Tejente.Knowledge.Postgres.AiCreditTest do
  # AIK8, AIK9: the month's counter of the AI credits on real connections: calls at once, and a deleted network.
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Shared.Domain.Scope

  alias Tejente.Knowledge.Shared.Infrastructure.{
    EctoAiUsageLog,
    NetworkStatusSubscriber,
    Repo
  }

  alias Tejente.Knowledge.Test.Postgres
  alias Tejente.NetworksContracts.NetworkDeleted

  @moduletag :postgres
  @at ~U[2026-12-31 23:59:59.999Z]
  @month ~D[2026-12-01]

  setup_all do: Postgres.real_connections()

  setup do
    %{d: Postgres.world().d, acme: Scope.new("acme"), globex: Scope.new("globex")}
  end

  defp entry(cost, extra \\ %{}) do
    Map.merge(
      %{
        at: @at,
        kind: "chat",
        operation: "ask",
        model: "m",
        cost: Decimal.new(cost),
        cost_source: "provider",
        status: "ok",
        ai_credit: true
      },
      extra
    )
  end

  defp month(scope), do: EctoAiUsageLog.month_spent(scope, @month)

  defp rows(network) do
    [[count]] =
      Repo.query!("SELECT count(*) FROM knowledge.ai_usage_log WHERE network_id = $1", [network]).rows

    count
  end

  test "AIK8 calls recorded at once add all their costs to the counter", %{
    acme: acme,
    globex: globex
  } do
    1..20
    |> Enum.map(fn n ->
      scope = if rem(n, 2) == 0, do: acme, else: globex
      Task.async(fn -> EctoAiUsageLog.record(scope, entry("0.05")) end)
    end)
    |> Task.await_many()

    assert Decimal.equal?(month(acme), "1.00")
    assert rows("acme") == 10
    assert rows("globex") == 10
  end

  test "AIK8 a call whose row is refused adds nothing", %{acme: acme} do
    assert_raise Postgrex.Error, fn ->
      EctoAiUsageLog.record(acme, entry("1", %{status: "late"}))
    end

    assert Decimal.equal?(month(acme), 0)
    assert rows("acme") == 0
  end

  test "AIK8 deleting the network removes its rows and leaves the counter", %{d: d, acme: acme} do
    :ok = EctoAiUsageLog.record(acme, entry("0.30"))

    :ok = NetworkStatusSubscriber.handle(%NetworkDeleted{network_id: "acme"}, d)

    assert rows("acme") == 0
    assert Decimal.equal?(month(acme), "0.30")

    # a call that ends after the delete is not recorded, so it is not counted either (TN13)
    assert_raise Tejente.Knowledge.Shared.Domain.DomainError, fn ->
      EctoAiUsageLog.record(acme, entry("1"))
    end

    assert Decimal.equal?(month(acme), "0.30")
  end

  test "AIK8 the counter holds no network and no data of one" do
    %{rows: rows} =
      Repo.query!(
        "SELECT column_name FROM information_schema.columns WHERE table_schema = 'knowledge' AND table_name = 'ai_credit_months'"
      )

    assert rows |> List.flatten() |> Enum.sort() == ["month", "spent_usd", "updated_at"]
  end
end
