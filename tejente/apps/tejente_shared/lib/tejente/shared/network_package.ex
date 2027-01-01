defmodule Tejente.Shared.NetworkPackage do
  @moduledoc """
  The file a network is exported to (ADR-156): a zip with `manifest.json`, one `data/<collection>.jsonl` per
  collection (one JSON object a line) and `files/<sha256>` (each content once). This module says what the
  format is; `Writer` and `Reader` write and read it a piece at a time, `Manifest` says what is in one, and
  `Table` and `Classification` are how each context declares what of its tables travels. It belongs to no
  context: none of them depends on another to use it.
  """

  # An integer of the format alone, apart from the version of Tejente (NP6).
  @format_version 1
  @manifest "manifest.json"
  @collection ~r/\A[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)?\z/
  @sha256 ~r/\A[0-9a-f]{64}\z/

  @gigabyte 1_073_741_824
  @limits %{
    max_entries: 200_000,
    max_entry_bytes: 16 * @gigabyte,
    max_total_bytes: 64 * @gigabyte,
    max_line_bytes: 32 * 1_048_576,
    max_manifest_bytes: 64 * 1_048_576,
    # how many times its compressed size an entry, or the whole package, may expand, once above the floor
    max_ratio: 200,
    ratio_floor_bytes: 10 * 1_048_576,
    total_ratio_floor_bytes: @gigabyte
  }

  @typedoc "Why a package is refused, with the entry, collection or number it is about."
  @type refusal :: {atom(), term()}

  def format_version, do: @format_version
  def manifest_path, do: @manifest

  @doc "The limits of a package; `overrides` replaces some of them."
  @spec limits(keyword()) :: map()
  def limits(overrides \\ []), do: Map.merge(@limits, Map.new(overrides))

  def collection_path(collection), do: "data/" <> collection <> ".jsonl"
  def file_path(sha256), do: "files/" <> sha256

  @doc "What an entry name is: the manifest, the lines of a collection, a file, or nothing of the format."
  @spec kind(String.t()) :: :manifest | {:collection, String.t()} | {:file, String.t()} | :error
  def kind(@manifest), do: :manifest

  def kind("data/" <> rest) do
    name = String.replace_suffix(rest, ".jsonl", "")

    if name <> ".jsonl" == rest and Regex.match?(@collection, name),
      do: {:collection, name},
      else: :error
  end

  def kind("files/" <> sha), do: if(sha256?(sha), do: {:file, sha}, else: :error)
  def kind(_), do: :error

  def sha256?(value), do: is_binary(value) and Regex.match?(@sha256, value)
end
