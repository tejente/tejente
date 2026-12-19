defmodule Tejente.Knowledge.Workflows.Application.ListWorkflows do
  @moduledoc """
  workflow list (WF5): the templates of the areas the actor sees, proposed or active, or with
  `archived: true` the archived ones; `area` narrows to one. There is one per area, so no pages.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Workflows.Application.Support
  alias Tejente.Knowledge.Workflows.Domain.Workflow

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> list(d, actor_id, cmd) end)

  defp list(d, actor_id, cmd) do
    actor = Context.resolve!(d, actor_id)
    areas = cmd[:area] && [Support.area!(d, actor, cmd.area).id]
    states = if cmd[:archived], do: [:archived], else: Workflow.open_states()

    found =
      for w <- d.workflows.list(d.scope, %{areas: areas, states: states}),
          {workflow, versions} <- [Support.seen(d, actor, w.id, d.scope)],
          do: Support.summary(d, actor, workflow, versions)

    %{workflows: found}
  end
end
