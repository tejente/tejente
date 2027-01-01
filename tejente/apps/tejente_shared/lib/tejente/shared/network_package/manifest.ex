defmodule Tejente.Shared.NetworkPackage.Manifest do
  @moduledoc """
  `manifest.json` (NP5): the version of the format, the version of Tejente that wrote the package, the id and
  name of the network, the date, how many lines each collection has and the size and sha256 of every other
  entry. Pure.
  """
  alias Tejente.Shared.NetworkPackage
  alias Tejente.Shared.NetworkPackage.Json

  @enforce_keys [:format_version, :tejente_version, :network, :created_at, :collections, :entries]
  defstruct [:format_version, :tejente_version, :network, :created_at, :collections, :entries]

  @type entry :: %{size: non_neg_integer(), sha256: String.t()}
  @type t :: %__MODULE__{
          format_version: pos_integer(),
          tejente_version: String.t(),
          network: %{id: String.t(), name: String.t()},
          created_at: DateTime.t(),
          collections: %{String.t() => non_neg_integer()},
          entries: %{String.t() => entry()}
        }

  @spec encode(t()) :: binary()
  def encode(%__MODULE__{} = manifest) do
    JSON.encode!(%{
      "formatVersion" => manifest.format_version,
      "tejenteVersion" => manifest.tejente_version,
      "network" => %{"id" => manifest.network.id, "name" => manifest.network.name},
      "createdAt" => DateTime.to_iso8601(manifest.created_at),
      "collections" => manifest.collections,
      "entries" =>
        for {path, entry} <- Enum.sort(manifest.entries) do
          %{"path" => path, "size" => entry.size, "sha256" => entry.sha256}
        end
    })
  end

  @doc """
  The manifest in `text`, checked; `collections` are the ones the reader knows. A newer format is said before
  anything else of the manifest is looked at: what it says may mean something else.
  """
  @spec parse(binary(), [String.t()], map()) :: {:ok, t()} | {:error, NetworkPackage.refusal()}
  def parse(text, collections, limits \\ NetworkPackage.limits()) do
    with {:ok, %{} = json} <- Json.decode(text, limits.max_manifest_values, limits),
         :ok <- version(json["formatVersion"]),
         {:ok, tejente} <- text(json["tejenteVersion"], "tejenteVersion"),
         {:ok, network} <- network(json["network"]),
         {:ok, created_at} <- date(json["createdAt"]),
         {:ok, counts} <- counts(json["collections"]),
         {:ok, entries} <- entries(json["entries"]),
         :ok <- known(counts, collections),
         :ok <- matching(counts, entries) do
      {:ok,
       %__MODULE__{
         format_version: json["formatVersion"],
         tejente_version: tejente,
         network: network,
         created_at: created_at,
         collections: counts,
         entries: entries
       }}
    else
      {:error, {reason, _} = refusal}
      when reason in [:newer_format, :bad_manifest, :unknown_collection] ->
        {:error, refusal}

      {:error, :too_complex} ->
        {:error, {:too_complex, NetworkPackage.manifest_path()}}

      # not JSON, or not an object
      _ ->
        bad("json")
    end
  end

  defp bad(what), do: {:error, {:bad_manifest, what}}

  defp version(version) when is_integer(version) and version > 0 do
    if version > NetworkPackage.format_version(),
      do: {:error, {:newer_format, version}},
      else: :ok
  end

  defp version(_), do: bad("formatVersion")

  defp text(value, _field) when is_binary(value) and value != "", do: {:ok, value}
  defp text(_, field), do: bad(field)

  defp network(%{"id" => id, "name" => name}) do
    with {:ok, id} <- text(id, "network.id"),
         {:ok, name} <- text(name, "network.name"),
         do: {:ok, %{id: id, name: name}}
  end

  defp network(_), do: bad("network")

  defp date(value) when is_binary(value) do
    case DateTime.from_iso8601(value) do
      {:ok, date, _} -> {:ok, date}
      _ -> bad("createdAt")
    end
  end

  defp date(_), do: bad("createdAt")

  defp counts(%{} = counts) do
    if Enum.all?(counts, fn {_, n} -> is_integer(n) and n >= 0 end),
      do: {:ok, counts},
      else: bad("collections")
  end

  defp counts(_), do: bad("collections")

  defp entries(list) when is_list(list) do
    Enum.reduce_while(list, {:ok, %{}}, fn item, {:ok, entries} ->
      case entry(item) do
        {path, entry} when not is_map_key(entries, path) ->
          {:cont, {:ok, Map.put(entries, path, entry)}}

        _ ->
          {:halt, bad("entries")}
      end
    end)
  end

  defp entries(_), do: bad("entries")

  defp entry(%{"path" => path, "size" => size, "sha256" => sha})
       when is_binary(path) and is_integer(size) and size >= 0 do
    case {NetworkPackage.kind(path), NetworkPackage.sha256?(sha)} do
      {{:collection, _}, true} -> {path, %{size: size, sha256: sha}}
      {{:file, ^sha}, true} -> {path, %{size: size, sha256: sha}}
      _ -> :error
    end
  end

  defp entry(_), do: :error

  defp known(counts, collections) do
    case Enum.sort(Map.keys(counts) -- collections) do
      [] -> :ok
      [name | _] -> {:error, {:unknown_collection, name}}
    end
  end

  # every collection counted has its entry of lines, and the other way round
  defp matching(counts, entries) do
    listed =
      for {path, _} <- entries, {:collection, name} <- [NetworkPackage.kind(path)], do: name

    if Enum.sort(listed) == Enum.sort(Map.keys(counts)), do: :ok, else: bad("collections")
  end
end
