defmodule Tejente.Knowledge.Postgres.NoticesTest do
  # The tables of the notices to external systems (XN1, XN5, XN11, XN13, ADR-142).
  use ExUnit.Case, async: false

  import Tejente.Knowledge.Test.NoticesWorld

  alias Tejente.Knowledge.Shared.Infrastructure.Repo
  alias Tejente.Knowledge.Test.Postgres

  @moduletag :postgres

  setup_all do: Postgres.real_connections()

  # the statements the queue of notices adds to an event: its savepoint and its own queries
  defp queue_statements(fun) do
    prefix = Repo.config()[:telemetry_prefix] ++ [:query]
    test = self()
    ref = make_ref()

    :telemetry.attach(
      inspect(ref),
      prefix,
      fn _, _, %{query: query}, _ -> send(test, {ref, query}) end,
      nil
    )

    fun.()
    :telemetry.detach(inspect(ref))
    for query <- drain(ref), query =~ ~r/external_|notifies IS NOT NULL/, do: query
  end

  defp drain(ref) do
    receive do
      {^ref, query} -> [query | drain(ref)]
    after
      0 -> []
    end
  end

  defp recent(w, system), do: w.d.deliveries.recent(w.d.scope, system, 100)

  setup do
    w = Postgres.world()
    system!(w, "extsys_a")
    w
  end

  test "XN1 the stored version keeps notifies beside data, which the release before reads whole", w do
    {:ok, created} = propose(w, %{notifies: [asks("extsys_a", ["case.started"])]})
    approve!(w, created.version_id)

    %{rows: [[data, notifies]]} =
      Repo.query!("SELECT data, notifies FROM knowledge.workflow_versions WHERE id = $1", [
        created.version_id
      ])

    # the fields of a version in the release before (`struct!` refuses any other)
    before = ~w(id workflow_id area number name description phases author created_at decided_by
                decided_at reason state)

    assert Map.keys(data["f"]) -- before == []
    assert data["$s"] == "Elixir.Tejente.Knowledge.Workflows.Domain.WorkflowVersion"
    assert notifies != nil
    assert w.d.workflows.get_version(w.d.scope, created.version_id).notifies != []
  end

  test "XN4 queues with the event, one row by system and event, each case with its own number", w do
    workflow!(w, %{notifies: [asks("extsys_a", ["case.started", "case.advanced"])]})
    %{work_id: analyse, case_id: case_id} = start!(w)
    close!(w, analyse)
    start!(w, "Other")

    assert [
             %{event: "case.started", number: 1},
             %{event: "case.advanced", number: 2, case_id: ^case_id},
             %{event: "case.started", number: 1}
           ] = w |> recent("extsys_a") |> Enum.sort_by(&{&1.case_id != case_id, &1.number})
  end

  test "XN5 with no system named, a case or work event costs three statements and any other none", w do
    workflow!(w)
    %{work_id: analyse} = start!(w)

    # WorkClosed, CaseAdvanced, WorkCreated and WorkAssigned
    statements = queue_statements(fn -> close!(w, analyse) end)
    assert length(statements) == 12

    loose = fn ->
      {:ok, _} =
        Tejente.Knowledge.Work.Application.Create.run(w.d, "marta", %{
          request_id: Tejente.Knowledge.Test.Fixture.req(),
          area: "projects",
          title: "Loose"
        })
    end

    # one WorkCreated of a work whose case is not at hand: looked up, and there is none
    assert length(queue_statements(loose)) == 3

    # an event that is not of a case nor of a work: WorkflowProposed
    assert queue_statements(fn -> {:ok, _} = propose(w, %{area: "building-solutions"}) end) == []
  end

  test "XN5 a queue the database refuses leaves the case moved and the events written", w do
    workflow!(w, %{notifies: [asks("extsys_a", ["case.started", "case.advanced"])]})

    Repo.query!(
      "ALTER TABLE knowledge.external_deliveries ADD CONSTRAINT refuse_all CHECK (false) NOT VALID"
    )

    on_exit(fn ->
      Repo.query!("ALTER TABLE knowledge.external_deliveries DROP CONSTRAINT refuse_all")
    end)

    log =
      ExUnit.CaptureLog.capture_log(fn ->
        %{work_id: analyse} = start!(w, "Secret client name")
        assert is_binary(close!(w, analyse))
      end)

    assert log =~ "external notices not queued"
    refute log =~ "Secret client"
    assert recent(w, "extsys_a") == []

    assert %{rows: [[n]]} =
             Repo.query!("SELECT count(*) FROM knowledge.events WHERE type = 'CaseAdvanced'")

    assert n == 1
  end

  test "XN1 a version that tells nobody stores no notifies", w do
    created = workflow!(w)

    assert %{rows: [[nil]]} =
             Repo.query!("SELECT notifies FROM knowledge.workflow_versions WHERE id = $1", [
               created.version_id
             ])
  end
end
