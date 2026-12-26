defmodule Tejente.Knowledge.Follows.Domain.Events do
  @moduledoc """
  The changes a person may follow (WF39): each name with the event type it comes from, whether it takes a
  filter by phase and the fields its own title and body may use (WF49). This one list validates `events`, fills
  the queue and feeds `help`.
  """

  @type spec :: %{name: String.t(), type: String.t(), phases?: boolean(), fields: [String.t()]}

  # what every event has, what is of a case and what is of a work of one
  @common ~w(workflow.name area actor date)
  @case @common ++ ~w(case.name case.id phase link)
  @work @case ++ ~w(work.title work.state assignee)

  @list (for {name, type, fields} <- [
               {"case.started", "CaseStarted", @case ++ ~w(assignee)},
               {"case.advanced", "CaseAdvanced", @case ++ ~w(phase.previous assignee)},
               {"case.finished", "CaseFinished", @case ++ ~w(summary)},
               {"case.stalled", "CaseStalled", @case ++ ~w(phase.previous reason)},
               {"case.blocked", "CaseBlocked", @case ++ ~w(reason assignee)},
               {"case.resumed", "CaseResumed", @case ++ ~w(assignee)},
               {"case.cancelled", "CaseCancelled", @case ++ ~w(reason)},
               {"work.created", "WorkCreated", @work},
               {"work.assigned", "WorkAssigned", @work},
               {"work.state_changed", "WorkStateChanged", @work ++ ~w(reason)},
               {"work.closed", "WorkClosed", @work ++ ~w(work.outcome reason)},
               {"work.overdue", "WorkOverdue", @work},
               {"workflow.proposed", "WorkflowProposed", @common},
               {"workflow.approved", "WorkflowApproved", @common},
               {"workflow.rejected", "WorkflowRejected", @common ++ ~w(reason)},
               {"workflow.archived", "WorkflowArchived", @common ++ ~w(reason)}
             ] do
           %{
             name: name,
             type: type,
             phases?: not String.starts_with?(name, "workflow."),
             fields: fields
           }
         end)

  @spec all() :: [spec()]
  def all, do: @list

  @spec names() :: [String.t()]
  def names, do: Enum.map(@list, & &1.name)

  @doc "The event of this name, or nil."
  @spec fetch(term()) :: spec() | nil
  def fetch(name), do: Enum.find(@list, &(&1.name == name))

  @doc "The event an event type of the domain is followed as, or nil."
  @spec by_type(String.t()) :: spec() | nil
  def by_type(type), do: Enum.find(@list, &(&1.type == type))
end
