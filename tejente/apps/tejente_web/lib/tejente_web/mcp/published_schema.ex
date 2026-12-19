defmodule TejenteWeb.Mcp.PublishedSchema do
  @moduledoc """
  The input schema as `tools/list` shows it (ADR-053). `Schemas` wraps `required` and `enum` in
  `anyOf` so that `phantom_mcp` leaves those messages to us (ADR-049), but some clients render an
  `anyOf` without a type as `unknown` and hide every argument. Here they go back to their plain place.
  Validation does not change: it keeps reading the wrapped form.
  """

  @doc "A tool of the `tools/list` answer, with its input schema unwrapped."
  @spec tool(map()) :: map()
  def tool(%{inputSchema: schema} = tool), do: %{tool | inputSchema: plain(schema)}

  defp plain(%{anyOf: [branch]} = node) when is_map_key(branch, :required),
    do: node |> Map.delete(:anyOf) |> Map.merge(branch) |> plain()

  defp plain(%{anyOf: [%{enum: _} = branch]} = node),
    do: node |> Map.delete(:anyOf) |> Map.merge(branch) |> plain()

  defp plain(%{} = node), do: Map.new(node, fn {key, value} -> {key, plain(value)} end)
  defp plain(list) when is_list(list), do: Enum.map(list, &plain/1)
  defp plain(value), do: value
end
