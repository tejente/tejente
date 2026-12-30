defmodule Tejente.Knowledge.Forms.Application.Destinations do
  @moduledoc false
  # What the use cases of forms ask of the workflow of a destination (FM36, FM38).
  alias Tejente.Knowledge.Forms.Domain.Destination
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Workflows.Domain.{Workflow, WorkflowVersion}

  @doc "Refuses a destination that cannot work today: what `publish` puts in force is checked."
  @spec check!(Deps.t(), term(), map(), Destination.t() | nil) :: :ok
  def check!(_d, _tx, _area, nil), do: :ok

  def check!(%Deps{} = d, tx, area, destination) do
    version = live!(d, tx, area, destination.workflow_id)
    first = hd(version.phases)
    blocker = destination.completes_first_phase && Destination.blocker(first)

    if blocker,
      do:
        refuse!(
          "A submission cannot complete the phase #{first.name}: #{blocker}. " <>
            "Take completesFirstPhase off or change the workflow"
        )

    found = d.forbidden.detect(destination.prefix || "", area.policy.forbidden_data)

    if found != [],
      do:
        Context.fail!(
          :forbidden_data,
          "The prefix holds forbidden data (#{hd(found).rule}) that area #{area.id} does not keep"
        )

    :ok
  end

  @doc "The live version of the workflow of `area`, or nil."
  def live(%Deps{} = d, reader, area_id) do
    with [%Workflow{} = workflow | _] <-
           d.workflows.list(reader, %{areas: [area_id], states: [:active]}),
         %WorkflowVersion{} = version <-
           WorkflowVersion.live(d.workflows.versions(reader, workflow.id)) do
      version
    else
      _ -> nil
    end
  end

  # the same answer for a workflow of another area and one that does not exist
  defp live!(d, tx, area, id) do
    case live(d, tx, area.id) do
      %WorkflowVersion{workflow_id: ^id} = version -> version
      _ -> refuse!("#{id} is not the active, approved workflow of area #{area.id}")
    end
  end

  defp refuse!(message), do: Context.fail!(:invalid_destination, message)

  @doc """
  `result` with `warning` when version `number` of the form sends its submissions to a workflow that tells
  an external system (FM38): what was sent cannot be deleted there.
  """
  def warned(%Deps{} = d, reader, result, form, number) do
    with %{destination: %{}} <- d.forms.get_version(reader, form.id, number),
         %WorkflowVersion{} = version <- live(d, reader, form.area),
         true <- tells?(version) do
      Map.put(
        result,
        :warning,
        "The workflow of area #{form.area} tells external systems of its cases, and they get the whole " <>
          "submission, e-mail addresses included: what was sent cannot be deleted there."
      )
    else
      _ -> result
    end
  end

  defp tells?(version),
    do: version.notifies != [] or Enum.any?(version.phases, &match?(%{system: _}, &1.responsible))
end
