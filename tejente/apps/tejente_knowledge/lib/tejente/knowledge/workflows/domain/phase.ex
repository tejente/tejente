defmodule Tejente.Knowledge.Workflows.Domain.Phase do
  @moduledoc """
  One phase of a workflow template (ADR-080). `responsible` is exactly one of `%{person: id}`,
  `%{agent_of: id}` (an agent of that person), `%{role: id}` or `%{system: id}` (an external system, ADR-143); `closes` what it asks to close;
  `work_title` and `work_description` the template of the work of the phase; `next` the phase that
  follows, or `branches` a yes/no question (`%{answer: "yes" | "no", to: name}`, without `to` the
  workflow ends there); neither, the workflow ends after it. `expected_time` is an ISO 8601 date
  duration counted from the take, and `on_overdue` `"reopen"` (only a role phase) to give a late work back to its
  role, nil to only tell. When it is blocked it goes to the phase `blocked_exit`, or `blocked_handoff`
  (`%{person: id}` or `%{role: id}`) is sent a handoff (ADR-082).
  """
  @enforce_keys [:name, :responsible, :closes, :work_title]
  defstruct [
    :name,
    :responsible,
    :closes,
    :work_title,
    :work_description,
    :next,
    :branches,
    :expected_time,
    :blocked_exit,
    :on_overdue,
    :blocked_handoff,
    requires_approval: false
  ]

  @type responsible :: %{
          optional(:person) => String.t(),
          optional(:agent_of) => String.t(),
          optional(:role) => String.t(),
          optional(:system) => String.t()
        }
  @type t :: %__MODULE__{}

  @doc "The phases that follow this one by `next` or a branch (not the blocked exit)."
  @spec follows(t()) :: [String.t()]
  def follows(%__MODULE__{next: next, branches: branches}),
    do: Enum.reject([next | Enum.map(branches || [], & &1[:to])], &is_nil/1)
end
