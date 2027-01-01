defmodule Tejente.Shared.NetworkPackage.Classification do
  @moduledoc """
  Checks and applies the `Table`s a context declares. `gaps/2` compares them with the tables and columns that
  exist: a test of each context fails on any, so a new table or column is classified before it is merged (NP1).
  """
  alias Tejente.Shared.NetworkPackage.Table

  @doc "What differs between the declared tables and `schema`, `%{table => columns}`. `[]` when nothing does."
  @spec gaps([Table.t()], %{String.t() => [String.t()]}) :: [tuple()]
  def gaps(tables, schema) do
    declared = Enum.frequencies_by(tables, & &1.name)

    unclassified =
      for {name, _} <- schema, not Map.has_key?(declared, name), do: {:unclassified_table, name}

    unknown =
      for {name, _} <- declared, not Map.has_key?(schema, name), do: {:unknown_table, name}

    twice = for {name, count} <- declared, count > 1, do: {:declared_twice, name}

    Enum.sort(unclassified ++ unknown ++ twice ++ Enum.flat_map(tables, &own_gaps(&1, schema)))
  end

  @doc "The collections of a package: the tables that travel."
  @spec collections([Table.t()]) :: [String.t()]
  def collections(tables), do: for(%{class: :travels, name: name} <- tables, do: name)

  @doc """
  `value` of `column` without what the table says it must not carry. Keys of `value` are strings. It raises
  `ArgumentError` when the document does not have the shape the path was written for: what cannot be found
  cannot be said to be left out.
  """
  @spec redact(Table.t(), String.t(), term()) :: term()
  def redact(%Table{redacted: redacted}, column, value) do
    redacted
    |> Map.get(column, [])
    |> Enum.reduce(value, fn {path, _reason}, value -> delete(value, path) end)
  end

  # Nothing there, so nothing to leave out.
  defp delete(nil, _path), do: nil
  defp delete(value, _path) when value == %{}, do: value

  defp delete(%{} = value, [key]), do: Map.delete(value, key)

  defp delete(%{} = value, [key | rest]) when is_map_key(value, key),
    do: Map.update!(value, key, &delete(&1, rest))

  defp delete(_value, path),
    do:
      raise(ArgumentError, "a document has not the shape to leave out #{Enum.join(path, ".")} of")

  defp own_gaps(%Table{name: name} = table, schema) do
    no_reason = if blank?(table.reason), do: [{:no_reason, name}], else: []

    case {table.class, Map.fetch(schema, name)} do
      {:travels, {:ok, columns}} -> no_reason ++ column_gaps(table, columns)
      _ -> no_reason
    end
  end

  defp column_gaps(%Table{name: name} = table, columns) do
    declared = table.columns ++ Map.keys(table.carried_as) ++ Map.keys(table.left_out)

    reasons =
      Map.to_list(table.left_out) ++
        for({column, {_field, reason}} <- table.carried_as, do: {column, reason}) ++
        for({column, pieces} <- table.redacted, {_path, reason} <- pieces, do: {column, reason}) ++
        Map.to_list(table.added)

    named = declared ++ Map.keys(table.redacted) ++ table.order

    for(column <- columns -- declared, do: {:unclassified_column, name, column}) ++
      for(column <- Enum.uniq(named) -- columns, do: {:unknown_column, name, column}) ++
      for(
        {column, count} <- Enum.frequencies(declared),
        count > 1,
        do: {:declared_twice, name, column}
      ) ++
      for(
        column <- Map.keys(table.redacted) -- table.columns,
        column in columns,
        do: {:redacts_what_is_not_carried, name, column}
      ) ++
      for({column, reason} <- reasons, blank?(reason), do: {:no_reason, name, column})
  end

  defp blank?(reason), do: reason in [nil, ""]
end
