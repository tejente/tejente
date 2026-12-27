defmodule Tejente.Knowledge.Cases.Application.Status do
  @moduledoc """
  workflow status (WF21): where the cases of each workflow stand, of the areas the actor sees (`area` for one):
  how many are open, done, cancelled, stalled and behind the approved version, and the open ones by phase. A workflow with no case is left
  out.
  """
  alias Tejente.Knowledge.Cases.Application.Support
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd \\ %{}, _opts \\ %{}),
    do: Context.run(fn -> status(d, actor_id, cmd) end)

  defp status(d, actor_id, cmd) do
    actor = Context.resolve!(d, actor_id)
    areas = Support.areas!(d, actor, cmd[:area])

    live = Support.live_numbers(d, areas)

    workflows =
      d.cases.list(d.scope, %{areas: areas})
      |> Enum.group_by(& &1.workflow_id)
      |> Enum.map(&counts(&1, live))
      |> Enum.sort_by(&{&1.area, &1.workflow_id})

    %{workflows: workflows}
  end

  defp counts({workflow_id, [first | _] = cases}, live) do
    open = Enum.filter(cases, &(&1.state == :open))

    %{
      workflow_id: workflow_id,
      area: first.area,
      open: length(open),
      done: Enum.count(cases, &(&1.state == :done)),
      cancelled: Enum.count(cases, &(&1.state == :cancelled)),
      stalled: Enum.count(open, & &1.stalled),
      behind: Enum.count(open, &Support.behind?(&1, live)),
      phases: Enum.frequencies_by(open, & &1.phase)
    }
  end
end
