defmodule Tejente.Knowledge.Work.Domain.CaseClosing do
  @moduledoc """
  What closing the work of a phase means for its case (ADR-081), implemented by `cases`: the work context
  knows nothing of workflows. `deps`, `work` and `ctx` are those of the closing use case.
  """

  @doc "What closing the work asks for, or `nil` for a work of no case."
  @callback asks(deps :: term(), work :: struct()) :: map() | nil

  @doc """
  Before anything is written or proposed: refuses (raising a domain error) a close that the phase does not
  allow, such as an approval without the capability `decide` or a missing yes/no answer.
  """
  @callback check!(
              deps :: term(),
              work :: struct(),
              outcome :: atom(),
              cmd :: map(),
              opts :: map()
            ) ::
              :ok

  @doc "The work as it closes, with what the phase records on it (who approved)."
  @callback record(
              deps :: term(),
              work :: struct(),
              outcome :: atom(),
              actor_id :: String.t(),
              at :: DateTime.t()
            ) :: {struct(), map()}

  @doc """
  Inside the closing unit of work: advances the case and creates the next work. `nil` for a work of no case.
  The result is `%{case_id, state, phase, next_work_id, notify, stalled}`: `notify` is who has to be sent the
  handoff of the next work.
  """
  @callback advance(
              deps :: term(),
              ctx :: term(),
              tx :: term(),
              closed :: struct(),
              cmd :: map()
            ) ::
              map() | nil

  @doc "After the closing is saved: tells the owner of a case that did not advance."
  @callback after_close(
              deps :: term(),
              actor_id :: String.t(),
              result :: map(),
              request_id :: String.t(),
              opts :: map()
            ) :: :ok
end
