defmodule Tejente.Knowledge.Follows.Domain.FollowStore do
  @moduledoc """
  Workflow subscriptions and the queue of their mails (ADR-125). An item of the queue is
  `%{follow_id, recipient, event_id, queued_at, data}`, one by follow and event; a read one also has `seq`,
  `sent_at` and `tried_at`. `waiting` means not sent. Apart from the queue, each mail that went out is recorded
  by person, which is what the hourly limit counts (WF51): it survives the end of a subscription.
  """
  alias Tejente.Knowledge.Follows.Domain.Follow
  alias Tejente.Knowledge.Shared.Domain.Tx

  @type item :: %{
          required(:follow_id) => String.t(),
          required(:recipient) => String.t(),
          required(:event_id) => String.t(),
          required(:queued_at) => DateTime.t(),
          required(:data) => map(),
          optional(:seq) => integer()
        }

  @callback get(Tx.reader(), id :: String.t()) :: Follow.t() | nil
  @callback find(Tx.reader(), recipient :: String.t(), workflow_id :: String.t()) ::
              Follow.t() | nil

  @doc "Of a person, in creation order."
  @callback for_recipient(Tx.reader(), recipient :: String.t()) :: [Follow.t()]

  @doc "Of the workflows of an area, in creation order; it locks nothing."
  @callback for_area(Tx.reader(), area :: String.t()) :: [Follow.t()]

  @callback all(Tx.reader()) :: [Follow.t()]
  @callback save(Tx.t(), Follow.t()) :: :ok

  @doc "Removes the follow and its queue."
  @callback remove(Tx.t(), id :: String.t()) :: :ok

  @callback remove_for_recipient(Tx.t(), recipient :: String.t()) :: :ok

  @doc "Queues an item; a follow keeps one per event."
  @callback enqueue(Tx.t(), item()) :: :ok

  @doc """
  Who has items waiting: first those never tried, then the least recently tried. Without those who wait for
  the hour: `per_hour` mails or more after `since`, one of them the grouped one above the limit.
  """
  @callback waiting_recipients(
              Tx.reader(),
              limit :: pos_integer(),
              since :: DateTime.t(),
              per_hour :: pos_integer()
            ) :: [String.t()]

  @doc "The waiting items of a person, never tried first, then the least recently tried, each with its `tried_at`."
  @callback waiting(Tx.reader(), recipient :: String.t(), limit :: pos_integer()) :: [item()]

  @callback waiting?(Tx.reader(), follow_id :: String.t()) :: boolean()
  @callback mark_sent(Tx.t(), seqs :: [integer()], DateTime.t()) :: :ok
  @callback mark_tried(Tx.t(), seqs :: [integer()], DateTime.t()) :: :ok
  @callback drop(Tx.t(), seqs :: [integer()]) :: :ok

  @doc "Records one mail sent to a person; `over_limit?` for the grouped one above the limit."
  @callback record_mail(
              Tx.t(),
              recipient :: String.t(),
              at :: DateTime.t(),
              over_limit? :: boolean()
            ) ::
              :ok

  @doc "The mails recorded after `since`, one boolean each: whether it was the one above the limit."
  @callback mails_since(Tx.reader(), recipient :: String.t(), since :: DateTime.t()) :: [
              boolean()
            ]

  @doc "Forgets what was queued at or before `before`, sent or not, and the mails recorded before it."
  @callback purge(Tx.t(), before :: DateTime.t()) :: :ok

  @doc """
  Runs `fun` apart from the transaction around it: when it raises, what it wrote is undone, the failure is
  logged by its kind and `about` (ids only, never text) and the transaction goes on. Always `:ok`.
  """
  @callback isolated(Tx.t(), about :: String.t(), (-> term())) :: :ok
end
