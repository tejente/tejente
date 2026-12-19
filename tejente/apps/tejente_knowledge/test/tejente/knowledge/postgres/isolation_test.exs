defmodule Tejente.Knowledge.Postgres.IsolationTest do
  @moduledoc "B3, ADR-031: what two networks share in PostgreSQL, which is nothing, locks included."
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Test.Postgres

  @moduletag :postgres

  setup_all do: Postgres.real_connections()

  setup do
    Postgres.empty!()
    uow = Tejente.Knowledge.Shared.Infrastructure.EctoUnitOfWork
    %{uow: uow, acme: Scope.new("acme"), globex: Scope.new("globex")}
  end

  defp elapsed(fun) do
    started = System.monotonic_time(:millisecond)
    fun.()
    System.monotonic_time(:millisecond) - started
  end

  test "TN7 a held lock on acme/sales does not block globex/sales", ctx do
    parent = self()

    holder =
      Task.async(fn ->
        ctx.uow.in_area(ctx.acme, "sales", fn _tx ->
          send(parent, :locked)
          Process.sleep(300)
        end)
      end)

    assert_receive :locked

    other_network = elapsed(fn -> ctx.uow.in_area(ctx.globex, "sales", fn _tx -> :ok end) end)
    same_network = elapsed(fn -> ctx.uow.in_area(ctx.acme, "sales", fn _tx -> :ok end) end)
    Task.await(holder)

    assert other_network < 150
    assert same_network >= 150
  end

  test "TN7 the lock of the same area name in two networks is a different lock", ctx do
    # two writers, one per network, holding "sales" at once: neither waits for the other
    both =
      Task.async_stream([ctx.acme, ctx.globex], fn scope ->
        ctx.uow.in_area(scope, "sales", fn _tx -> Process.sleep(200) end)
      end)

    started = System.monotonic_time(:millisecond)
    Enum.to_list(both)
    assert System.monotonic_time(:millisecond) - started < 350
  end
end
