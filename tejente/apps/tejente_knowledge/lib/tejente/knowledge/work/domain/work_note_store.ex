defmodule Tejente.Knowledge.Work.Domain.WorkNoteStore do
  @moduledoc """
  The notes of the works. A note is added once and only removed after, which deletes its text. The writers of
  one work hold the lock of its area, so `count/2` gives the place of the next one.
  """
  alias Tejente.Knowledge.Shared.Domain.Tx
  alias Tejente.Knowledge.Work.Domain.WorkNote

  @doc "Stores a new note."
  @callback add(Tx.t(), WorkNote.t()) :: :ok

  @doc "The note of that work, or nil."
  @callback get(Tx.reader(), work_id :: String.t(), id :: String.t()) :: WorkNote.t() | nil

  @doc "How many notes the work has, removed ones included."
  @callback count(Tx.reader(), work_id :: String.t()) :: non_neg_integer()

  @doc "Up to `limit` notes of the work, newest first, those before place `before` (nil = from the newest)."
  @callback page(Tx.reader(), work_id :: String.t(), before :: pos_integer() | nil, pos_integer()) ::
              [WorkNote.t()]

  @doc "Deletes the text of the note and keeps who removed it and when."
  @callback remove(Tx.t(), id :: String.t(), by :: String.t(), DateTime.t()) :: :ok
end
