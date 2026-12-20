defmodule Tejente.Knowledge.Shared.Infrastructure.Codec do
  @moduledoc """
  Elixir terms as `jsonb` that come back identical. The domain objects live whole in the `data`
  column; the other columns only filter.

  Scalars, strings and lists are stored as they are. Everything JSON cannot say
  is a one-key object (`$a` atom, `$dt` date-time, `$s` struct…); maps are
  always tagged (`$am` atom keys, `$m` any keys), so a stored map is never taken
  for a tag. Atoms and struct modules are created from stored names: the column
  is written only by this module, inside the network's own rows (ADR-031).
  NUL characters are dropped from strings: Postgres rejects them and document
  text may carry them.
  """

  @spec encode(term()) :: term()
  def encode(nil), do: nil
  def encode(value) when is_boolean(value) or is_number(value), do: value
  def encode(value) when is_binary(value), do: String.replace(value, <<0>>, "")
  def encode(value) when is_atom(value), do: %{"$a" => Atom.to_string(value)}
  def encode(value) when is_list(value), do: Enum.map(value, &encode/1)
  def encode(%DateTime{} = value), do: %{"$dt" => DateTime.to_iso8601(value)}
  def encode(%NaiveDateTime{} = value), do: %{"$ndt" => NaiveDateTime.to_iso8601(value)}
  def encode(%Date{} = value), do: %{"$d" => Date.to_iso8601(value)}
  def encode(%MapSet{} = value), do: %{"$ms" => value |> MapSet.to_list() |> encode()}

  def encode(%module{} = value),
    do: %{"$s" => Atom.to_string(module), "f" => value |> Map.from_struct() |> atom_map()}

  def encode(value) when is_tuple(value), do: %{"$t" => value |> Tuple.to_list() |> encode()}

  def encode(value) when is_map(value) do
    if Enum.all?(Map.keys(value), &is_atom/1),
      do: %{"$am" => atom_map(value)},
      else: %{"$m" => Enum.map(value, fn {k, v} -> [encode(k), encode(v)] end)}
  end

  @doc "`encode/1` of a struct without `fields`, for what a store keeps beside `data` (ADR-081)."
  @spec encode_without(struct(), [atom()]) :: map()
  def encode_without(%_{} = value, fields) do
    %{"f" => stored} = encoded = encode(value)
    %{encoded | "f" => Map.drop(stored, Enum.map(fields, &Atom.to_string/1))}
  end

  @spec decode(term()) :: term()
  def decode(value) when is_list(value), do: Enum.map(value, &decode/1)
  def decode(%{"$a" => name}), do: String.to_atom(name)
  def decode(%{"$dt" => iso}), do: iso |> DateTime.from_iso8601() |> elem(1)
  def decode(%{"$ndt" => iso}), do: NaiveDateTime.from_iso8601!(iso)
  def decode(%{"$d" => iso}), do: Date.from_iso8601!(iso)
  def decode(%{"$ms" => items}), do: items |> decode() |> MapSet.new()
  def decode(%{"$t" => items}), do: items |> decode() |> List.to_tuple()
  def decode(%{"$am" => fields}), do: atom_fields(fields)
  def decode(%{"$m" => pairs}), do: Map.new(pairs, fn [k, v] -> {decode(k), decode(v)} end)

  def decode(%{"$s" => module, "f" => fields}),
    do: struct!(String.to_atom(module), atom_fields(fields))

  def decode(value), do: value

  defp atom_map(map), do: Map.new(map, fn {k, v} -> {Atom.to_string(k), encode(v)} end)
  defp atom_fields(fields), do: Map.new(fields, fn {k, v} -> {String.to_atom(k), decode(v)} end)
end
