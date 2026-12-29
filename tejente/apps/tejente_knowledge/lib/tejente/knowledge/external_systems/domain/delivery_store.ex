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

  @doc """
  Makes the notice already queued for that system and event carry the links of a work; false when there is
  none (ADR-143).
  """
  @callback attach(
              Tx.t(),
              system_id :: String.t(),
              event_id :: String.t(),
              work_id :: String.t(),
              visit :: pos_integer()
            ) :: boolean()

  @doc """
  Ends the codes of the phase notices of a work, or of a system; with a list of areas, only those of a case of
  no one of them.
  """
  @callback end_codes(
              Tx.t(),
              {:work, String.t()} | {:system, String.t(), [String.t()] | :none},
              now :: DateTime.t()
            ) :: :ok

  @doc """
  Queues again, as from `now`, the phase notices marked delivered with no time of first delivery: a release
  that does not know the links sent them without (ADR-143).
  """
  @callback requeue_unlinked(Tx.t(), now :: DateTime.t()) :: :ok

  @doc "The latest phase notice of the work, or `nil`."
  @callback of_work(Tx.reader(), work_id :: String.t()) :: Delivery.t() | nil

  @doc """
  The phase notices that will bring no answer and were not told yet (XP11): dropped, with the code ended, or
  delivered 7 days ago or more. The ones never tried first, then the oldest, at most 100; not those postponed
  to after `now`.
  """
  @callback unanswered(Tx.reader(), now :: DateTime.t()) :: [Delivery.t()]

  @doc "What could not be told now is not listed again before `until`."
  @callback postpone(Tx.t(), Delivery.t(), until :: DateTime.t()) :: :ok

  @doc "Marks a notice of that generation as told. False when it was already, or is of another generation."
  @callback handed_off(Tx.t(), Delivery.t(), now :: DateTime.t()) :: boolean()

  @doc "The notice of that id, locked for writing when `reader` is a transaction; else nil."
  @callback get(Tx.reader(), id :: String.t()) :: Delivery.t() | nil

  @doc "The systems with a notice to try at `now`, the one that waits longest first."
  @callback due(Tx.reader(), now :: DateTime.t()) :: [String.t()]

  @doc """
  Takes the next notice of a system that is to be tried at `now` and that nobody holds, one never tried
  before any that was: it is held until
  `lease_until` and counts one more attempt. Two servers never take the same one.
  """
  @callback claim(
              Tx.t(),
              system_id :: String.t(),
              now :: DateTime.t(),
              lease_until :: DateTime.t()
            ) ::
              Delivery.t() | nil

  @doc """
  Writes what became of a claimed notice. A delivered one is written whatever happened to the row meanwhile;
  any other only while the row is still waiting with the same count of attempts.
  """
  @callback finish(Tx.t(), Delivery.t()) :: :ok

  @doc "Writes a notice as it is."
  @callback save(Tx.t(), Delivery.t()) :: :ok

  @doc "Tries at `now` what of a system waits for a later time after it failed because the system was down."
  @callback hurry(Tx.t(), system_id :: String.t(), now :: DateTime.t()) :: :ok

  @doc """
  Drops what waits for a system, as `result`; with a list of areas, only what is of a case of no one of them.
  """
  @callback drop_waiting(
              Tx.t(),
              system_id :: String.t(),
              keep_areas :: [String.t()] | :none,
              result :: :disabled | :area,
              now :: DateTime.t()
            ) :: :ok

  @doc "Drops as `:expired` what waits, is past its end and nobody holds."
  @callback expire(Tx.t(), now :: DateTime.t()) :: :ok

  @doc "Removes the notices that no longer wait and were queued before `before`."
  @callback purge(Tx.t(), before :: DateTime.t()) :: :ok

  @doc "The systems, of all, whose last answered attempt failed."
  @callback failing(Tx.reader()) :: [String.t()]

  @doc "The last `limit` notices of a system, the latest first."
  @callback recent(Tx.reader(), system_id :: String.t(), limit :: pos_integer()) :: [Delivery.t()]
end
