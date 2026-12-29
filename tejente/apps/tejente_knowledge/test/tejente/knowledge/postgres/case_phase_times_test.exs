defmodule Tejente.Knowledge.Postgres.CasePhaseTimesTest do
  @moduledoc "WF85 (ADR-082): what phase-times reads in PostgreSQL."
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Cases.Application.PhaseTimes
  alias Tejente.Knowledge.Cases.Domain.Case
  alias Tejente.Knowledge.Shared.Infrastructure.Repo
  alias Tejente.Knowledge.Test.Contracts.Helpers
  alias Tejente.Knowledge.Test.InMemory.Clock
  alias Tejente.Knowledge.Test.Postgres
  alias Tejente.Knowledge.Work.Domain.Work
  alias Tejente.Knowledge.Workflows.Domain.{Phase, Workflow, WorkflowVersion}

  @moduletag :postgres

  @t0 ~U[2026-06-01 09:00:00.000000Z]
  defp at(seconds), do: DateTime.add(@t0, seconds, :second)

  setup_all do: Postgres.real_connections()

  setup do
    w = Postgres.world()
    Clock.set(w.env, at(10_000))

    workflow = %Workflow{
      id: "workflow_1",
      area: "projects",
      author: "marta",
      created_at: @t0,
      state: :active
    }

    version = %WorkflowVersion{
      id: "wfv_1",
      workflow_id: "workflow_1",
      area: "projects",
      number: 1,
      name: "Proposals",
      phases: [
        %Phase{name: "Plan", responsible: %{person: "marta"}, closes: "c", work_title: "Plan"}
      ],
      author: "marta",
      created_at: @t0,
      state: :approved
    }

    write(w, fn tx ->
      :ok = w.d.workflows.save(tx, workflow)
      :ok = w.d.workflows.save_version(tx, version)
    end)

    {:ok, w: w}
  end

  defp write(w, fun), do: w.d.uow.in_area(w.d.scope, "projects", fun)

  # a case done in `seconds`, whose only work waited 10 s
  defp done(w, tx, n, seconds) do
    work =
      Work.create(%{
        id: "work_#{n}",
        area: "projects",
        title: "Plan",
        author: "marta",
        case_id: "case_#{n}",
        phase: "Plan",
        visit: 1,
        at: @t0
      })

    {:ok, work} = Work.move(work, :in_progress, "marta", at(10), nil)
    {:ok, work} = Work.close(work, :done, "Ready.", "marta", at(seconds))

    c =
      %{
        id: "case_#{n}",
        area: "projects",
        workflow_id: "workflow_1",
        version_id: "wfv_1",
        version: 1,
        name: "Acme",
        author: "marta",
        at: @t0
      }
      |> Case.start()
      |> Case.open_step("Plan", work.id, "marta", @t0)
      |> Case.close_step(work.id, %{outcome: :done, by: "marta"}, at(seconds))
      |> Case.finish("marta", at(seconds))

    :ok = w.d.work.save(tx, work)
    :ok = w.d.cases.save(tx, c)
  end

  defp times(w, cmd, opts \\ %{}) do
    PhaseTimes.run(w.d, "marta", Map.merge(%{id: "workflow_1"}, cmd), opts)
  end

  # the queries one call makes, and what it answers
  defp queries(w, cmd) do
    test = self()
    handler = "queries-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler,
      Repo.config()[:telemetry_prefix] ++ [:query],
      fn _, _, %{query: query}, _ -> send(test, {handler, query}) end,
      nil
    )

    {:ok, result} = times(w, cmd)
    :telemetry.detach(handler)
    {result, drain(handler, [])}
  end

  defp drain(handler, acc) do
    receive do
      {^handler, query} -> drain(handler, [query | acc])
    after
      0 -> acc
    end
  end

  test "WF85 the number of queries does not grow with the number of cases", %{w: w} do
    write(w, &done(w, &1, 1, 100))
    {one, of_one} = queries(w, %{})

    write(w, fn tx -> Enum.each(2..30, &done(w, tx, &1, 100 * &1)) end)
    {many, of_many} = queries(w, %{})

    assert [%{visits: 1, taken: 1}] = one.phases
    assert [%{visits: 30, taken: 30, waiting_median_seconds: 10}] = many.phases
    # the 15th and the 27th of 100, 200 … 3000
    assert [%{median_seconds: 1_500, p90_seconds: 2_700}] = many.phases
    assert of_one != []
    assert length(of_many) == length(of_one)
  end

  test "WF85 the period is applied to the stored instants", %{w: w} do
    write(w, fn tx -> Enum.each([100, 200, 300], &done(w, tx, &1, &1)) end)

    {:ok, result} = times(w, %{since: "2026-06-01T11:03:20+02:00", until: at(250)})

    assert result.cases.done == 1
    assert [%{visits: 1}] = result.phases
  end

  test "WF85 2,001 cases are refused, and 2,000 are answered", %{w: w} do
    write(w, fn tx ->
      for n <- 1..2_000 do
        :ok =
          w.d.cases.save(
            tx,
            Helpers.stored_case("case_#{n}",
              area: "projects",
              workflow_id: "workflow_1",
              state: :done,
              created_at: @t0,
              ended_at: at(n)
            )
          )
      end
    end)

    assert {:ok, %{cases: %{done: 2_000}}} = times(w, %{})

    write(w, &done(w, &1, 2_001, 100))

    assert {:error, %{code: :invalid_input, message: message}} = times(w, %{})
    assert message =~ "shorter period"
    # a shorter period is answered
    assert {:ok, %{cases: %{done: 100}}} = times(w, %{since: at(1_901)})
  end
end
