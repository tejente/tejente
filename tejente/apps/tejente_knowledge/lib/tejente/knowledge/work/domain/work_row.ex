defmodule Tejente.Knowledge.Work.Domain.WorkRow do
  @moduledoc """
  A work as a list reads it to decide whether it passes the filters and where it goes in the order, without
  loading it (PF34). It is not a `Work`: a field it does not hold raises instead of reading empty, and
  `title` and `description` are `%NotLoaded{}` unless the words are asked for. Who sees it is
  decided by its `area`, as of a work.
  """
  alias Tejente.Knowledge.Shared.Domain.NotLoaded

  @fields [
    :id,
    :area,
    :state,
    :priority,
    :due_at,
    :author,
    :created_at,
    :assignees,
    :links,
    :phase,
    :system
  ]

  @enforce_keys @fields
  defstruct @fields ++ [title: %NotLoaded{}, description: %NotLoaded{}]

  @type t :: %__MODULE__{}

  @doc "The row of a work; with `words?`, also its title and description."
  @spec of(Tejente.Knowledge.Work.Domain.Work.t(), boolean()) :: t()
  def of(work, words?) do
    fields = if words?, do: [:title, :description | @fields], else: @fields
    struct!(__MODULE__, Map.take(work, fields))
  end
end
