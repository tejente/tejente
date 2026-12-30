defmodule Tejente.Knowledge.Forms.Domain.CaseOpener do
  @moduledoc """
  The port by which a submission becomes a case (FM39); the cases implement it. `deps` are those of the use
  cases.
  """

  @doc """
  Opens the case of the submission, as the network, if it has a destination and none yet, and tells who is
  responsible; a second call opens none. `{:ok, :nothing}` when there is nothing to open, `{:error, why}`
  when it could not: `why` is stored with the submission and holds no submitted data.
  """
  @callback open(deps :: term(), submission_id :: String.t(), opts :: map()) ::
              {:ok, map() | :nothing} | {:error, String.t()}

  @doc "Whether nobody has started or changed the case, so that spam may cancel it (FM52)."
  @callback untouched?(deps :: term(), reader :: term(), case_id :: String.t()) :: boolean()

  @doc """
  Cancels the case when it is untouched, inside the unit of work of who marks its submission as spam, and
  returns the works it closed; `:left` when somebody touched it or it already ended.
  """
  @callback cancel_untouched(
              deps :: term(),
              context :: term(),
              tx :: term(),
              case_id :: String.t()
            ) ::
              {:cancelled, [String.t()]} | :left

  @doc "After the transaction of a cancellation: tells the works that waited for those closed."
  @callback closed(deps :: term(), work_ids :: [String.t()]) :: term()
end
