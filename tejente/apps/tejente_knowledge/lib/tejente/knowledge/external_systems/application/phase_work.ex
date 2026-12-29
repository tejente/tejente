defmodule Tejente.Knowledge.ExternalSystems.Application.PhaseWork do
  @moduledoc """
  Whether the work of a phase notice is still what its system has to do (ADR-143): the case is on it, it is
  not closed, it is that system's and on the same visit.
  """
  alias Tejente.Knowledge.Cases.Domain.Case
  alias Tejente.Knowledge.ExternalSystems.Domain.Delivery
  alias Tejente.Knowledge.Work.Domain.Work

  @spec held?(Delivery.t(), Work.t() | nil, Case.t() | nil) :: boolean()
  def held?(delivery, %Work{} = work, %Case{state: :open} = c),
    do:
      Work.open?(work) and work.system == delivery.system_id and work.assignees == [] and
        work.visit == delivery.visit and Case.current?(c, work.id)

  def held?(_delivery, _work, _case), do: false
end
