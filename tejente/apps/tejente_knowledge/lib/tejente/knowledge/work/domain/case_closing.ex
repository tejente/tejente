defmodule Tejente.Knowledge.Work.Domain.CaseClosing do
  @moduledoc """
  What closing the work of a phase means for its case (ADR-081), implemented by `cases`: the work context
  knows nothing of workflows. `deps`, `work` and `ctx` are those of the closing use case.
  """

  @doc "What closing the work asks for, or `nil` for a work of no case."
  @callback asks(deps :: term(), work :: struct()) :: map() | nil

  @doc """
  Before anything is written or proposed: refuses (raising a domain error) a close that the phase does not
  allow, such as an approval without the capability `decide` or a missing yes/no answer. Asked twice: before
  anything is proposed, and again inside the closing unit of work, where the case cannot change.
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

  @doc "Before a phase work is blocked: refuses (raising) a route the key may not take (ADR-082)."
  @callback check_block!(deps :: term(), work :: struct(), opts :: map()) :: :ok

  @doc """
  Inside the blocking unit of work, with the work already saved as blocked: takes the route of its phase. `nil`
  when it has none; otherwise as `advance/5`, with `escalate` when a handoff has to be sent.
  """
  @callback blocked(
              deps :: term(),
              ctx :: term(),
              tx :: term(),
              work :: struct(),
              reason :: String.t()
            ) :: map() | nil

  @doc """
  After the closing or the block is saved: tells the owner of a case that did not advance, or whoever the phase
  hands a block to. Answers `[%{to, status}]` for the handoffs of a block.
  """
  @callback after_close(
              deps :: term(),
              actor_id :: String.t(),
              result :: map(),
              request_id :: String.t(),
              opts :: map()
            ) :: [map()]
end
