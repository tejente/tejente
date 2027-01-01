defmodule Tejente.Shared.NetworkPackage.Table do
  @moduledoc """
  What a package does with one table of a network (NP1). Its `class` is `:travels` (it is a collection of the
  package), `:rebuilt` (the destination computes it again) or `:left_out`, each with its `reason`.

  Of a table that travels, every column is declared once: in `columns` (carried as it is), in `carried_as`
  (`column => {field, reason}`: a line has `field`, a part of what the column holds, and not the column) or in
  `left_out` (`column => reason`). `redacted` takes pieces out of a `jsonb` column (`column => [{path,
  reason}]`), `added` are fields of a line that no column of the table holds, and `order` are the columns the
  lines are written in the order of.
  """
  @enforce_keys [:name, :class, :reason]
  defstruct [
    :name,
    :class,
    :reason,
    columns: [],
    carried_as: %{},
    left_out: %{},
    redacted: %{},
    added: %{},
    order: []
  ]

  @type t :: %__MODULE__{
          name: String.t(),
          class: :travels | :rebuilt | :left_out,
          reason: String.t(),
          columns: [String.t()],
          carried_as: %{String.t() => {String.t(), String.t()}},
          left_out: %{String.t() => String.t()},
          redacted: %{String.t() => [{[String.t()], String.t()}]},
          added: %{String.t() => String.t()},
          order: [String.t()]
        }

  @doc "A table that travels. `columns` may be a string of names separated by spaces."
  @spec travels(String.t(), String.t(), keyword()) :: t()
  def travels(name, reason, options) do
    options =
      Keyword.update!(options, :columns, fn
        columns when is_binary(columns) -> String.split(columns)
        columns -> columns
      end)

    struct!(__MODULE__, [name: name, class: :travels, reason: reason] ++ options)
  end

  @spec rebuilt(String.t(), String.t()) :: t()
  def rebuilt(name, reason), do: %__MODULE__{name: name, class: :rebuilt, reason: reason}

  @spec left_out(String.t(), String.t()) :: t()
  def left_out(name, reason), do: %__MODULE__{name: name, class: :left_out, reason: reason}
end
