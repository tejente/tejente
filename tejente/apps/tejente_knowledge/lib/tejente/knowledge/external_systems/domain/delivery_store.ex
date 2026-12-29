defmodule Tejente.Knowledge.ExternalSystems.Domain.DeliveryStore do
  @moduledoc """
  The port of the notices to external systems (ADR-142): one row by system and event, which is the queue
  while it waits and the log after. A row holds ids, the name of the event and what became of it, never a text
  of a case.
  """
  alias Tejente.Knowledge.ExternalSystems.Domain.Delivery
  alias Tejente.Knowledge.Shared.Domain.Tx

  @typedoc """
  Where an event happened: the version of a case already at hand, or a case or a work to look up.
  """
  @type source ::
          {:version, version_id :: String.t(), case_id :: String.t(), area :: String.t()}
          | {:case, String.t()}
          | {:work, String.t()}

  @typedoc "The case of an event, what its version tells and, looked up by a work, the phase of it."
  @type told :: %{
          required(:case_id) => String.t(),
          required(:area) => String.t(),
          required(:notifies) => [map()],
          optional(:phase) => String.t() | nil
        }

  @doc "The case of `source` when its version tells some system, in one read; else nil."
  @callback notifying(Tx.t(), source()) :: told() | nil

  @doc """
  Runs `fun` so that an error of it undoes only what it wrote: the transaction of the event stays usable. The
  error is logged by its kind and `about`, which holds ids only.
  """
  @callback isolated(Tx.t(), about :: String.t(), (-> :ok)) :: :ok

  @doc "The next number of the notices of a case, from 1."
  @callback next_number(Tx.t(), case_id :: String.t()) :: pos_integer()

  @doc """
  Queues a notice, once by system and event. Nothing is queued for a system that is disabled or has no values
  in use.
  """
  @callback enqueue(Tx.t(), Delivery.t()) :: :ok

  @doc "The last `limit` notices of a system, the latest first."
  @callback recent(Tx.reader(), system_id :: String.t(), limit :: pos_integer()) :: [Delivery.t()]
end
