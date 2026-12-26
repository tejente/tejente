defmodule Tejente.Knowledge.Follows.Domain.Events do
  @moduledoc """
  The changes a person may follow (WF39): each name with the event type it comes from and whether it takes a
  filter by phase. This one list validates `events`, fills the queue and feeds `help`.
  """

  @type spec :: %{name: String.t(), type: String.t(), phases?: boolean()}

  @list (for {name, type} <- [
               {"case.started", "CaseStarted"},
               {"case.advanced", "CaseAdvanced"},
               {"case.finished", "CaseFinished"},
               {"case.stalled", "CaseStalled"},
               {"case.blocked", "CaseBlocked"},
               {"case.resumed", "CaseResumed"},
               {"case.cancelled", "CaseCancelled"},
               {"work.created", "WorkCreated"},
               {"work.assigned", "WorkAssigned"},
               {"work.state_changed", "WorkStateChanged"},
               {"work.closed", "WorkClosed"},
               {"work.overdue", "WorkOverdue"},
               {"workflow.proposed", "WorkflowProposed"},
               {"workflow.approved", "WorkflowApproved"},
               {"workflow.rejected", "WorkflowRejected"},
               {"workflow.archived", "WorkflowArchived"}
             ] do
           %{name: name, type: type, phases?: not String.starts_with?(name, "workflow.")}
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
