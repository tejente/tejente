defmodule Tejente.Knowledge.Imports.Infrastructure.SafeTerm do
  @moduledoc """
  Whether a stored document somebody else wrote may be given to `Codec.decode/1` (NI4), which makes atoms and
  structs out of what it reads. It walks the JSON as it is and refuses an atom that no code of `knowledge`
  writes, a struct that the collection does not keep, a field that struct has not, a value a closed field does
  not take and a map `Codec` would not have written. It makes no atom.
  """
  @max_depth 64
  # a number no column of the database nor code of Tejente reaches
  @max_number 1.0e15

  @root Path.expand("../../../../..", __DIR__)

  @sources Path.wildcard(Path.join(@root, "lib/**/*.ex")) ++
             Path.wildcard(Path.join(@root, "../tejente_knowledge_contracts/lib/**/*.ex"))

  for source <- @sources, do: @external_resource(source)

  # every atom the code of the context writes: a map key or a value of `Codec` is one of them
  @atoms @sources
         |> Enum.flat_map(fn source ->
           source
           |> File.read!()
           |> Code.string_to_quoted!()
           |> Macro.prewalk([], fn
             {:sigil_w, _, [{:<<>>, _, [words]}, ~c"a"]} = node, acc when is_binary(words) ->
               {node, Enum.map(String.split(words), &String.to_atom/1) ++ acc}

             atom, acc when is_atom(atom) ->
               {atom, [atom | acc]}

             node, acc ->
               {node, acc}
           end)
           |> elem(1)
         end)
         |> Enum.map(&Atom.to_string/1)
         |> MapSet.new()

  @doc "The atoms a document may hold."
  @spec atoms() :: MapSet.t()
  def atoms, do: @atoms

  @doc """
  `:ok`, or why not. `structs` are `%{module => %{field => allowed atoms}}`: the ones the document may hold and,
  of each, the fields with a closed set of values.
  """
  @spec check(term(), %{module() => %{atom() => [atom()]}}) :: :ok | {:error, String.t()}
  def check(json, structs) do
    names =
      Map.new(structs, fn {module, closed} -> {Atom.to_string(module), {module, closed}} end)

    walk(json, names, 0)
  end

  defp walk(_value, _structs, depth) when depth > @max_depth, do: {:error, "is nested too deep"}
  defp walk(value, _structs, _depth) when is_nil(value) or is_boolean(value), do: :ok
  defp walk(value, _structs, _depth) when is_number(value) and abs(value) < @max_number, do: :ok
  defp walk(value, _structs, _depth) when is_binary(value), do: :ok

  defp walk(list, structs, depth) when is_list(list), do: each(list, structs, depth)

  defp walk(%{"$a" => name} = map, _structs, _depth) when map_size(map) == 1, do: atom(name)

  defp walk(%{"$dt" => iso} = map, _structs, _depth) when map_size(map) == 1,
    do: date(iso, &DateTime.from_iso8601/1)

  defp walk(%{"$ndt" => iso} = map, _structs, _depth) when map_size(map) == 1,
    do: date(iso, &NaiveDateTime.from_iso8601/1)

  defp walk(%{"$d" => iso} = map, _structs, _depth) when map_size(map) == 1,
    do: date(iso, &Date.from_iso8601/1)

  defp walk(%{"$ms" => list} = map, structs, depth) when map_size(map) == 1 and is_list(list),
    do: each(list, structs, depth)

  defp walk(%{"$t" => list} = map, structs, depth) when map_size(map) == 1 and is_list(list),
    do: each(list, structs, depth)

  defp walk(%{"$s" => name, "f" => %{} = fields} = map, structs, depth)
       when map_size(map) == 2 do
    case structs do
      %{^name => {module, closed}} -> fields(fields, module, closed, structs, depth)
      _ -> {:error, "holds the struct #{inspect(name)}, which it may not"}
    end
  end

  defp walk(%{"$am" => %{} = fields} = map, structs, depth) when map_size(map) == 1 do
    if key = Enum.find(Map.keys(fields), &(not MapSet.member?(@atoms, &1))),
      do: {:error, "holds the unknown key #{inspect(key)}"},
      else: each(Map.values(fields), structs, depth)
  end

  defp walk(%{"$m" => pairs} = map, structs, depth) when map_size(map) == 1 and is_list(pairs) do
    if Enum.all?(pairs, &match?([_, _], &1)),
      do: each(Enum.concat(pairs), structs, depth),
      else: {:error, "holds a map that is not one"}
  end

  defp walk(_value, _structs, _depth), do: {:error, "holds a value Tejente does not write"}

  defp each(values, structs, depth) do
    Enum.reduce_while(values, :ok, fn value, :ok ->
      case walk(value, structs, depth + 1) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  defp fields(fields, module, closed, structs, depth) do
    known = Map.new(Map.keys(Map.from_struct(module.__struct__())), &{Atom.to_string(&1), &1})

    Enum.reduce_while(fields, :ok, fn {name, value}, :ok ->
      with {:ok, field} <- Map.fetch(known, name),
           :ok <- one_of(value, closed[field]),
           :ok <- walk(value, structs, depth + 1) do
        {:cont, :ok}
      else
        :error -> {:halt, {:error, "holds a field #{inspect(module)} has not: #{inspect(name)}"}}
        {:error, why} -> {:halt, {:error, why}}
      end
    end)
  end

  defp one_of(_value, nil), do: :ok

  defp one_of(value, allowed) do
    if Enum.any?(allowed, &(value == encoded(&1))),
      do: :ok,
      else: {:error, "holds a value a closed field does not take: #{inspect(value)}"}
  end

  defp encoded(nil), do: nil
  defp encoded(atom), do: %{"$a" => Atom.to_string(atom)}

  defp atom(name) do
    if is_binary(name) and MapSet.member?(@atoms, name),
      do: :ok,
      else: {:error, "holds the unknown value #{inspect(name)}"}
  end

  defp date(iso, parse) when is_binary(iso) do
    case parse.(iso) do
      {:ok, _} -> :ok
      {:ok, _, _} -> :ok
      _ -> {:error, "holds a date that is not one"}
    end
  end

  defp date(_iso, _parse), do: {:error, "holds a date that is not one"}
end
