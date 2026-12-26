defmodule Tejente.Knowledge.Postgres.StorageLedgerTest do
  # OR10 on real connections: files at once never pass the limit together, and it is the one of each network.
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.EctoStorageLedger, as: Ledger
  alias Tejente.Knowledge.Test.Postgres

  setup_all do: Postgres.real_connections()

  setup do
    Postgres.empty!()
    on_exit(&Postgres.empty!/0)
    {:ok, scope: Scope.new("estudio")}
  end

  defp file(n), do: %{key: "vault_#{n}", bytes: 30, upload: nil, part?: false}

  test "OR10 of many files at once only the ones that fit are taken", %{scope: scope} do
    answers =
      1..12
      |> Task.async_stream(&Ledger.reserve(scope, file(&1), 100, 60), max_concurrency: 8)
      |> Enum.map(fn {:ok, answer} -> answer end)

    assert Enum.count(answers, &(&1 == :ok)) == 3
    assert Ledger.used(scope, %{}, 60) == 90
  end

  test "OR10 the files of one network do not count in another", %{scope: scope} do
    other = Scope.new("otra")
    assert Ledger.reserve(scope, file(1), 30, 60) == :ok
    assert Ledger.reserve(other, file(1), 30, 60) == :ok
    :ok = Ledger.forget(other, "vault_1")
    assert Ledger.used(scope, %{}, 60) == 30
    assert Ledger.used(other, %{}, 60) == 0
  end

  test "OR10 the limit is what the installation says of the network, and none by default", %{
    scope: scope
  } do
    assert Ledger.limit(scope) == nil
    previous = Application.get_env(:tejente_knowledge, Ledger)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:tejente_knowledge, Ledger, previous),
        else: Application.delete_env(:tejente_knowledge, Ledger)
    end)

    Application.put_env(:tejente_knowledge, Ledger, limit: {String, :length})
    assert Ledger.limit(scope) == 7
  end
end
