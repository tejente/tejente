defmodule Tejente.Knowledge.Postgres.SystemPhaseTest do
  # XP15 (SPRINT-150, ADR-143): what a version and a work with a system look like to the release before.
  use ExUnit.Case, async: false

  import Tejente.Knowledge.Test.NoticesWorld, only: [start!: 1]
  import Tejente.Knowledge.Test.SystemPhaseWorld

  alias Tejente.Knowledge.Shared.Infrastructure.{Codec, Repo}
  alias Tejente.Knowledge.Test.Postgres

  @moduletag :postgres

  setup_all do: Postgres.real_connections()

  setup do
    w = Postgres.world()
    Tejente.Knowledge.Test.NoticesWorld.system!(w, "extsys_a", areas: ["projects"])
    %{w: w}
  end

  defp stored(sql, id) do
    %{rows: [row]} = Repo.query!(sql, [id])
    row
  end

  test "XP15 the release before reads the version, the work and the case, and leaves the system",
       %{w: w} do
    created = delivery!(w)
    started = start!(w)
    id = to_system!(w, started)

    [data, systems] =
      stored(
        "SELECT data, systems FROM knowledge.workflow_versions WHERE id = $1",
        created.version_id
      )

    # what that release loads: a phase of a person who is not a member, never a key it does not know
    assert [_, %{responsible: %{person: "extsys_a"} = responsible}, _] =
             Codec.decode(data).phases

    assert Map.keys(responsible) == [:person]
    assert systems != nil

    [work, system] = stored("SELECT data, system FROM knowledge.work_items WHERE id = $1", id)
    assert system == "extsys_a"
    refute Map.has_key?(work["f"], "system")

    [kase] = stored("SELECT data FROM knowledge.cases WHERE id = $1", started.case_id)
    refute inspect(kase) =~ "system"
  end
end
