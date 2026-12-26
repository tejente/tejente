defmodule Tejente.Knowledge.Postgres.FollowsTest do
  # WF41 on the real database: a failed statement inside the lookup of the workflow subscriptions does not
  # stop the write around it, and row level security keeps one network out of another.
  use ExUnit.Case, async: false

  import Tejente.Knowledge.Test.Contracts.Helpers, only: [day: 1]

  alias Tejente.Knowledge.Follows.Domain.Follow
  alias Tejente.Knowledge.Shared.Infrastructure.{Repo, Sql}
  alias Tejente.Knowledge.Test.Postgres

  @moduletag :postgres

  setup_all do: Postgres.real_connections()

  setup do
    %{d: Postgres.world().d}
  end

  defp follow(id),
    do: %Follow{
      id: id,
      recipient: "pedro",
      workflow_id: "workflow_#{id}",
      area: "projects",
      created_at: day(1),
      events: [%{event: "case.started", phases: nil}]
    }

  test "WF41 a database error inside `isolated` leaves the transaction usable", %{d: d} do
    log =
      ExUnit.CaptureLog.capture_log(fn ->
        d.uow.in_area(d.scope, "projects", fn tx ->
          :ok = d.follows.save(tx, follow("f1"))

          :ok =
            d.follows.isolated(tx, "CaseStarted event_1 in acme", fn ->
              :ok = d.follows.save(tx, follow("f2"))
              Repo.query!("SELECT 1 / 0")
            end)

          :ok = d.follows.save(tx, follow("f3"))
        end)
      end)

    assert d.follows.all(d.scope) |> Enum.map(& &1.id) == ~w(f1 f3)
    assert log =~ "Postgrex.Error"
    refute log =~ "pedro"
  end

  test "WF46 the rows of a network are not seen from another", %{d: d} do
    d.uow.in_area(d.scope, "projects", fn tx -> :ok = d.follows.save(tx, follow("f1")) end)

    for table <- ~w(workflow_follows workflow_mail) do
      assert [[true, true]] =
               Sql.instance_rows(
                 "SELECT relrowsecurity, relforcerowsecurity FROM pg_class WHERE oid = 'knowledge.#{table}'::regclass",
                 []
               )
    end

    assert d.follows.all(%{d.scope | network_id: "globex"}) == []
  end
end
