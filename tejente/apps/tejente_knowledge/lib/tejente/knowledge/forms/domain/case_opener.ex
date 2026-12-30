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
end
