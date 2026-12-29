defmodule Tejente.Knowledge.Work.Domain.WorkNote do
  @moduledoc """
  A note on a work: how it goes, written by who carries it for who takes it next. It lives apart from the
  work, so two writers lose nothing. `n` is its place among the notes of its work (from 1), which orders them
  and pages them. A removed note keeps its place, who wrote it and when, and has no text.
  """
  @enforce_keys [:id, :work_id, :n, :author, :at]
  defstruct [:id, :work_id, :n, :author, :agent, :text, :at, :removed_by, :removed_at]

  @type t :: %__MODULE__{}

  @max_text 2000
  @max_per_work 200

  def max_text, do: @max_text
  def max_per_work, do: @max_per_work

  @spec removed?(t()) :: boolean()
  def removed?(%__MODULE__{removed_at: at}), do: not is_nil(at)
end
