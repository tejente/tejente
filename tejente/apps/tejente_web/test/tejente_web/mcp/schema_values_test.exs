defmodule TejenteWeb.Mcp.SchemaValuesTest do
  # MC22: the values a schema advertises for a field the server turns into an atom are accepted by the
  # converter. ToolKit derives them from the schemas; this walks the same schemas as a client reads them
  # and sends every value, so a hand kept list could not drift again.
  use ExUnit.Case, async: true

  alias TejenteWeb.Mcp.{Definitions, ToolKit}

  defp enums(%{} = node, field, acc) do
    acc =
      case node do
        %{enum: values} -> [{field, values} | acc]
        _ -> acc
      end

    Enum.reduce(node, acc, fn
      {:properties, props}, acc ->
        Enum.reduce(props, acc, fn {name, schema}, acc -> enums(schema, name, acc) end)

      {_key, value}, acc ->
        enums(value, field, acc)
    end)
  end

  defp enums(list, field, acc) when is_list(list),
    do: Enum.reduce(list, acc, &enums(&1, field, &2))

  defp enums(_other, _field, acc), do: acc

  defp snake(field), do: field |> to_string() |> Macro.underscore() |> String.to_atom()

  defp advertised do
    for tool <- Definitions.tools(),
        {field, values} <- enums(Definitions.input(tool), nil, []),
        snake(field) in ToolKit.atom_fields(),
        value <- values,
        uniq: true,
        do: {tool, field, value}
  end

  test "MC22 every enum value of a schema converts for the fields turned into atoms" do
    assert advertised() != []

    for {tool, field, value} <- advertised() do
      args = %{
        to_string(field) =>
          if(snake(field) in ToolKit.atom_list_fields(), do: [value], else: value)
      }

      assert {:ok, converted} = ToolKit.input(args), "#{tool} #{field}: #{value}"
      [converted] = converted |> Map.values() |> List.flatten() |> Enum.take(1)
      assert converted == String.to_existing_atom(value), "#{tool} #{field}: #{value}"
    end
  end

  test "MC22 the explore lists the review queue pages are accepted" do
    for list <-
          ~w(proposals disputes gaps predicted skill_versions pointers pointer_revisions access) do
      assert {:ok, %{list: atom}} = ToolKit.input(%{"mode" => "to_review", "list" => list})
      assert atom == String.to_existing_atom(list)
    end
  end

  test "MC22 an unknown value or key is still refused, and no atom is made from it" do
    value = "zz_no_such_value_#{System.unique_integer([:positive])}"
    assert {:error, "list has an unknown value"} = ToolKit.input(%{"list" => value})
    assert {:error, "unknown argument " <> _} = ToolKit.input(%{value => "x"})

    assert_raise ArgumentError, fn -> String.to_existing_atom(value) end
  end

  test "MC22 every property of every schema, at any depth, is a key the converter knows" do
    for tool <- Definitions.tools(), key <- keys(Definitions.input(tool), []) do
      case ToolKit.input(%{key => "x"}) do
        {:error, "unknown argument " <> _} -> flunk("#{tool} advertises #{key}")
        _ -> :ok
      end
    end
  end

  defp keys(%{} = node, acc) do
    Enum.reduce(node, acc, fn
      {:properties, props}, acc ->
        Enum.reduce(props, acc, fn {name, schema}, acc ->
          keys(schema, [to_string(name) | acc])
        end)

      {_key, value}, acc ->
        keys(value, acc)
    end)
  end

  defp keys(list, acc) when is_list(list), do: Enum.reduce(list, acc, &keys(&1, &2))
  defp keys(_other, acc), do: acc
end
