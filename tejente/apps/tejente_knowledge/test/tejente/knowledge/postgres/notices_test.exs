defmodule Tejente.Knowledge.Postgres.NoticesTest do
  # The tables of the notices to external systems (XN1, XN5, XN11, XN13, ADR-142).
  use ExUnit.Case, async: false

  import Tejente.Knowledge.Test.NoticesWorld

  alias Tejente.Knowledge.Shared.Infrastructure.Repo
  alias Tejente.Knowledge.Test.Postgres

  @moduletag :postgres

  setup_all do: Postgres.real_connections()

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

  test "XN1 a version that tells nobody stores no notifies", w do
    created = workflow!(w)

    assert %{rows: [[nil]]} =
             Repo.query!("SELECT notifies FROM knowledge.workflow_versions WHERE id = $1", [
               created.version_id
             ])
  end
end
