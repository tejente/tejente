defmodule TejenteWeb.Mcp.Input do
  @moduledoc """
  The input of a tool, checked before its use case runs, with an error a model can act on (ADR-049).

  `phantom_mcp` validates the entry before the tool runs, but its message is a path and a reason
  (`$.ids: is required`): it names what is missing, never what was extra or how to send it. The
  `required` and `enum` of every schema travel inside `anyOf` (see `Definitions.Fields`), which phantom ignores
  and a client validates, so those two are checked here, together with the arguments the tool does not
  have (phantom ignores `additionalProperties`). A message names the field, says what was expected and,
  when the closest field of the tool is obvious, suggests it; `Hints` adds the way out that no generic
  rule can give (`claimId` is not `decide`'s: it is `ids`, a list).
  """

  alias TejenteWeb.Mcp.{Definitions, Hints}

  @doc """
  `:ok` when `args` is a valid input of `tool`, or `{:error, message}` with every problem found, as
  one text for the model.
  """
  @spec check(atom(), map()) :: :ok | {:error, String.t()}
  def check(tool, args) when is_map(args) do
    case errors(Definitions.input(tool), args, nil, tool) do
      [] -> :ok
      errors -> {:error, Enum.map_join(errors, " ", &sentence(&1, tool))}
    end
  end

  # One list of problems at this value and below; `path` is nil at the root.
  defp errors(schema, value, path, tool) do
    not_allowed(schema, value, path) ++
      unknown_arguments(schema, value, path) ++
      missing_fields(schema, value, path) ++
      children(schema, value, path, tool)
  end

  defp unknown_arguments(schema, value, path) when is_map(schema) and is_map(value),
    do: unknown(schema, value, path)

  defp unknown_arguments(_schema, _value, _path), do: []

  defp missing_fields(schema, value, path) when is_map(schema) and is_map(value),
    do: missing(schema, value, path)

  defp missing_fields(_schema, _value, _path), do: []

  defp unknown(%{additionalProperties: false} = schema, value, path) do
    properties = properties(schema)
    for key <- Map.keys(value), not Map.has_key?(properties, key), do: {:unknown, key, path}
  end

  defp unknown(_schema, _value, _path), do: []

  # The schema writes its fields both as atoms and as strings; a call sends strings.
  defp properties(schema) do
    for {key, field} <- schema[:properties] || %{}, into: %{}, do: {to_string(key), field}
  end

  defp missing(schema, value, path) do
    for key <- required(schema), not Map.has_key?(value, key), do: {:missing, key, path}
  end

  defp required(schema) do
    fields =
      (schema[:required] || []) ++
        for(%{required: keys} <- schema[:anyOf] || [], key <- keys, do: key)

    Enum.map(fields, &to_string/1)
  end

  defp not_allowed(schema, value, path) do
    case allowed(schema) do
      [] -> []
      allowed -> if value in allowed, do: [], else: [{:not_allowed, path, value, allowed}]
    end
  end

  # The values of an enum: in the schema or, as `Definitions.Fields` writes it, in its `anyOf`.
  defp allowed(schema) do
    (schema[:enum] || []) ++
      Enum.flat_map(schema[:anyOf] || [], fn branch -> branch[:enum] || [] end)
  end

  defp children(%{properties: _} = schema, value, path, tool) when is_map(value) do
    schema
    |> properties()
    |> Enum.filter(fn {key, _child} -> Map.has_key?(value, key) end)
    |> Enum.flat_map(fn {key, child} ->
      errors(child, Map.fetch!(value, key), join(path, key), tool)
    end)
  end

  defp children(%{items: items}, value, path, tool) when is_list(value) do
    value
    |> Enum.with_index()
    |> Enum.flat_map(fn {item, index} -> errors(items, item, "#{path || ""}[#{index}]", tool) end)
  end

  defp children(_schema, _value, _path, _tool), do: []

  defp join(nil, key), do: key
  defp join(path, key), do: "#{path}.#{key}"

  defp sentence({:unknown, key, path}, tool) do
    field = join(path, key) |> to_field()

    case Hints.unknown(tool, key) do
      nil ->
        case closest(key, keys(tool)) do
          nil -> ~s(unknown argument "#{field}": #{tool} takes #{Enum.join(keys(tool), ", ")}.)
          near -> ~s(unknown argument "#{field}"; the closest field of #{tool} is #{near}.)
        end

      hint ->
        hint
    end
  end

  defp sentence({:missing, key, path}, tool) do
    field = join(path, key) |> to_field()

    case Hints.missing(tool, key) do
      nil -> "#{tool} needs #{field}: it was not sent."
      hint -> "#{tool} needs #{field}: #{hint}"
    end
  end

  defp sentence({:not_allowed, path, value, allowed}, tool) do
    field = (path || "") |> to_field()
    allowed = "#{field} has #{inspect(value)}. Allowed: #{Enum.join(allowed, ", ")}."

    case Hints.not_allowed(tool, field, value) do
      nil -> allowed
      hint -> allowed <> " " <> hint
    end
  end

  # A path is the JSON name the model sent, without the array indexes of an example.
  defp to_field(path), do: String.replace(path, ~r/\[\d+\]/, "")

  defp keys(tool), do: tool |> Definitions.input() |> properties() |> Map.keys()

  defp closest(key, keys) do
    keys
    |> Enum.map(&{&1, String.jaro_distance(key, &1)})
    |> Enum.filter(fn {_key, score} -> score >= 0.75 end)
    |> Enum.max_by(fn {_key, score} -> score end, fn -> nil end)
    |> case do
      nil -> nil
      {near, _score} -> near
    end
  end
end
