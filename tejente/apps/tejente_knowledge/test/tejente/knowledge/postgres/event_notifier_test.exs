defmodule Tejente.Knowledge.Postgres.EventNotifierTest do
  # WB2: a new event of a network notifies its listeners, once per network and transaction.
  use ExUnit.Case, async: false

  import Tejente.Knowledge.Test.Contracts.Helpers, only: [event: 1]

  alias Tejente.Knowledge.Shared.Domain.Scope

  alias Tejente.Knowledge.Shared.Infrastructure.{
    EctoEventStore,
    EctoUnitOfWork,
    EventNotifier,
    Repo
  }

  alias Tejente.Knowledge.Test.Postgres

  @moduletag :postgres

  setup_all do: Postgres.real_connections()

  setup do
    Postgres.empty!()
    test = self()
    # supervised, as in the application: listening has started when it returns
    pid = start_supervised!({EventNotifier, on_event: &send(test, {:changed, &1})})
    %{pid: pid}
  end

  defp append(network, ids) do
    scope = Scope.new(network)

    EctoUnitOfWork.in_area(
      scope,
      "a",
      &EctoEventStore.append(&1, Enum.map(ids, fn id -> event(id) end))
    )
  end

  test "WB2 an event notifies the network it belongs to, once per transaction" do
    append("acme", ["e1", "e2", "e3"])
    assert_receive {:changed, "acme"}, 2_000
    refute_receive {:changed, _}, 300

    append("globex", ["e4"])
    assert_receive {:changed, "globex"}, 2_000
  end

  test "WB2 the listener keeps working after its connection is lost", %{pid: _pid} do
    # Kill every backend listening in THIS database: Postgrex must reconnect and listen again.
    # `datname` is mandatory: the test user is a superuser and `pg_stat_activity` shows every
    # database of the cluster, so without it this kills the listeners of a dev server sharing
    # the same Postgres (FATAL 57P01 `admin_shutdown` in its logs).
    Repo.query!("""
    SELECT pg_terminate_backend(pid) FROM pg_stat_activity
    WHERE query ILIKE 'LISTEN%' AND pid <> pg_backend_pid()
      AND datname = current_database()
    """)

    Process.sleep(1_500)

    append("acme", ["e9"])
    assert_receive {:changed, "acme"}, 5_000
  end
end
