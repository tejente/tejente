defmodule Tejente.Knowledge.ExternalSystems.Application.Waiting do
  @moduledoc """
  NI22: the systems that came with an import and were never confirmed here (ADR-158), so that their
  administrators are told: nothing reaches them until then. `used?` says that the approved version of an open
  workflow names it, as responsible of a phase or to be told; no workflow is named. Returns `%{waiting}`, each
  with `id`, `name` and `used?`.
  """
  alias Tejente.Knowledge.ExternalSystems.Application.Support
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Workflows.Domain.{Workflow, WorkflowVersion}
  alias Tejente.Shared.Actor

  @spec run(Deps.t(), Actor.t() | term()) :: {:ok, %{waiting: [map()]}} | {:error, term()}
  def run(%Deps{} = d, actor) do
    Context.run(fn ->
      _ = Support.admin!(d, actor)

      case Enum.filter(
             d.external_systems.list(d.scope),
             &(&1.waits_confirmation and not &1.disabled)
           ) do
        [] ->
          %{waiting: []}

        systems ->
          used = used(d)

          %{
            waiting:
              Enum.map(systems, &%{id: &1.id, name: &1.name, used?: MapSet.member?(used, &1.id)})
          }
      end
    end)
  end

  defp used(d) do
    d.scope
    |> d.workflows.list(%{areas: nil, states: Workflow.open_states()})
    |> Enum.flat_map(fn workflow ->
      case WorkflowVersion.live(d.workflows.versions(d.scope, workflow.id)) do
        nil -> []
        version -> named(version)
      end
    end)
    |> MapSet.new()
  end

  defp named(version),
    do:
      Enum.map(version.phases, & &1.responsible[:system]) ++
        Enum.map(version.notifies, & &1.system)
end
