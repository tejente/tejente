defmodule Tejente.Shared.NetworkPackage.Manifest do
  @moduledoc """
  `manifest.json` (NP5): the version of the format, the version of Tejente that wrote the package, the id and
  name of the network, the date, how many lines each collection has and the size and sha256 of every other
  entry, and the contents the network refers to that the package does not hold, with why (NP14). Pure.
  """
  alias Tejente.Shared.NetworkPackage
  alias Tejente.Shared.NetworkPackage.Json

  @enforce_keys [:format_version, :tejente_version, :network, :created_at, :collections, :entries]
  defstruct [
    :format_version,
    :tejente_version,
    :network,
    :created_at,
    :collections,
    :entries,
    missing: []
  ]

  @type entry :: %{size: non_neg_integer(), sha256: String.t()}
  @type missing :: %{sha256: String.t(), reason: String.t(), documents: [String.t()]}
  @type t :: %__MODULE__{
          format_version: pos_integer(),
          tejente_version: String.t(),
          network: %{id: String.t(), name: String.t()},
          created_at: DateTime.t(),
          collections: %{String.t() => non_neg_integer()},
          entries: %{String.t() => entry()},
          missing: [missing()]
        }

  @spec encode(t()) :: binary()
  def encode(%__MODULE__{} = manifest) do
    # said only when there is something to say, so a package with nothing missing is as one of format 1
    missing =
      if manifest.missing == [],
        do: %{},
        else: %{
          "missing" => Enum.map(manifest.missing, &Map.new(&1, fn {k, v} -> {"#{k}", v} end))
        }

    %{
      "formatVersion" => manifest.format_version,
      "tejenteVersion" => manifest.tejente_version,
      "network" => %{"id" => manifest.network.id, "name" => manifest.network.name},
      "createdAt" => DateTime.to_iso8601(manifest.created_at),
      "collections" => manifest.collections,
      "entries" =>
        for {path, entry} <- Enum.sort(manifest.entries) do
          %{"path" => path, "size" => entry.size, "sha256" => entry.sha256}
        end
    }
    |> Map.merge(missing)
    |> JSON.encode!()
  end

  @doc """
  The manifest in `text`, checked; `collections` are the ones the reader knows. A format that is not taken,
  newer or older, is said before anything else of the manifest is looked at: what it says may mean something
  else. Options: `limits` and `formats`, the range taken (the present one only).
  """
  @spec parse(binary(), [String.t()], keyword()) ::
          {:ok, t()} | {:error, NetworkPackage.refusal()}
  def parse(text, collections, options \\ []) do
    limits = Keyword.get_lazy(options, :limits, &NetworkPackage.limits/0)
    format = NetworkPackage.format_version()
    formats = Keyword.get(options, :formats, format..format)

    with {:ok, %{} = json} <- Json.decode(text, limits.max_manifest_values, limits),
         :ok <- version(json["formatVersion"], formats),
         {:ok, tejente} <- text(json["tejenteVersion"], "tejenteVersion"),
         {:ok, network} <- network(json["network"]),
         {:ok, created_at} <- date(json["createdAt"]),
         {:ok, counts} <- counts(json["collections"]),
         {:ok, entries} <- entries(json["entries"]),
         {:ok, missing} <- missing(Map.get(json, "missing", [])),
         :ok <- known(counts, collections),
         :ok <- matching(counts, entries) do
      {:ok,
       %__MODULE__{
         format_version: json["formatVersion"],
         tejente_version: tejente,
         network: network,
         created_at: created_at,
         collections: counts,
         entries: entries,
         missing: missing
       }}
    else
      {:error, {reason, _} = refusal}
      when reason in [:newer_format, :older_format, :bad_manifest, :unknown_collection] ->
        {:error, refusal}

      {:error, :too_complex} ->
        {:error, {:too_complex, NetworkPackage.manifest_path()}}

      # not JSON, or not an object
      _ ->
        bad("json")
    end
  end

  defp bad(what), do: {:error, {:bad_manifest, what}}

  # no format is 0 or less, but where a range says so
  defp version(version, oldest..newest//_) when is_integer(version) do
    cond do
      version > newest -> {:error, {:newer_format, version}}
      version >= oldest -> :ok
      version > 0 -> {:error, {:older_format, version}}
      true -> bad("formatVersion")
    end
  end

  defp version(_, _), do: bad("formatVersion")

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

  defp missing(list) when is_list(list) do
    Enum.reduce_while(list, {:ok, []}, fn item, {:ok, acc} ->
      case absent(item) do
        {:ok, absent} -> {:cont, {:ok, [absent | acc]}}
        :error -> {:halt, bad("missing")}
      end
    end)
    |> case do
      {:ok, acc} -> {:ok, Enum.reverse(acc)}
      error -> error
    end
  end

  defp missing(_), do: bad("missing")

  defp absent(%{"sha256" => sha, "reason" => reason, "documents" => documents})
       when is_binary(reason) and reason != "" and is_list(documents) do
    if NetworkPackage.sha256?(sha) and Enum.all?(documents, &is_binary/1),
      do: {:ok, %{sha256: sha, reason: reason, documents: documents}},
      else: :error
  end

  defp absent(_), do: :error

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
