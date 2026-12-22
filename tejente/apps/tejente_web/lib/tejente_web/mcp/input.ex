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

  A tool with several actions also refuses a field its called action does not use (IE7, ADR-097): the
  fields of an action are the ones its `help` entry lists, plus `requestId`. It depends only on the tool,
  the action and the names of the fields, never on areas, permissions or values.
  """

  alias TejenteWeb.Mcp.{Definitions, Hints}

  @doc """
  `:ok` when `args` is a valid input of `tool`, or `{:error, message}` with every problem found, as
  one text for the model.
  """
  @spec check(atom(), map()) :: :ok | {:error, String.t()}
  def check(tool, args) when is_map(args) do
    case errors(Definitions.input(tool), args, nil, tool) ++ of_other_actions(tool, args) do
      [] -> :ok
      errors -> {:error, Enum.map_join(errors, " ", &sentence(&1, tool))}
    end
  end

  # The fields of the tool the called action does not list. With an unknown or missing action there is
  # nothing to compare with: the enum or the tool itself says which actions there are.
  defp of_other_actions(tool, args) do
    case Definitions.help(tool) do
      %{selector: nil} ->
        []

      %{selector: selector, actions: actions} ->
        case Enum.find(actions, &(&1.name == args[selector])) do
          nil -> []
          action -> foreign(tool, args, [selector, "requestId" | listed(action)], action, actions)
        end
    end
  end

  defp foreign(tool, args, accepted, action, actions) do
    for key <- tool |> keys() |> Enum.sort(), Map.has_key?(args, key), key not in accepted do
      owners = for other <- actions, key in listed(other), do: other.name
      {:foreign, key, {action.name, closest(key, listed(action)), owners}}
    end
  end

  defp listed(action), do: action.required ++ action.optional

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

  defp sentence({:foreign, key, {action, near, owners}}, tool) do
    called = if action, do: "#{tool} #{action}", else: "#{tool} without action"
    refusal = "#{key} is not a field of #{called}"

    case Hints.foreign(tool, action, key) do
      nil -> refusal <> closest_of(action, near) <> belongs_to(owners)
      hint -> refusal <> ": " <> hint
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

  defp closest_of(_action, nil), do: "."

  defp closest_of(action, near),
    do: "; the closest field of #{action || "the call without action"} is #{near}."

  defp belongs_to([]), do: ""

  defp belongs_to(owners) do
    {without, named} = Enum.split_with(owners, &is_nil/1)
    owners = named ++ Enum.map(without, fn _ -> "the call without action" end)
    " It is a field of #{Enum.join(owners, ", ")}."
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
