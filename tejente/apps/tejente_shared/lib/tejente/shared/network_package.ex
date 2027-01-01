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
  # the length of a name of Postgres, so that a header stays short
  @collection ~r/\A[a-z][a-z0-9_]{0,62}(\.[a-z][a-z0-9_]{0,62})?\z/
  @sha256 ~r/\A[0-9a-f]{64}\z/

  @gigabyte 1_073_741_824
  @limits %{
    max_entries: 200_000,
    max_entry_bytes: 16 * @gigabyte,
    max_total_bytes: 64 * @gigabyte,
    max_line_bytes: 32 * 1_048_576,
    # `max_entries` entries of some 180 bytes each
    max_manifest_bytes: 48 * 1_048_576,
    # what decoding costs is the number of values, not the bytes (`Json`): the largest rows are an import of
    # 25 MB of text in segments, or a long history, some tens of thousands of values
    max_line_values: 500_000,
    # seven for each of `max_entries` entries, and the collections
    max_manifest_values: 1_600_000,
    # what any manifest may say, however few its entries: the missing contents are in it (NP14), eight values each
    min_manifest_values: 100_000,
    max_depth: 128,
    # Postgres writes the largest float in 309 digits
    max_number_chars: 512,
    # how many times its compressed size an entry may expand once above its floor, and the whole package
    # beyond the total floor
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

  @doc "How many values the manifest of a zip of `entries` entries may say."
  @spec manifest_values(map(), non_neg_integer()) :: non_neg_integer()
  def manifest_values(limits, entries),
    do: min(limits.max_manifest_values, max(limits.min_manifest_values, 10 * entries + 100))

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

  # what of a refusal may be shown to who does not read the package: a path of the format, never another name
  @shown ~r/\A(manifest\.json|data\/[a-z][a-z0-9_.]{0,130}\.jsonl|files\/[0-9a-f]{64})\z/

  @doc """
  A refusal of `Reader` in words: its code and, when it is a path of the format, where. Any other name comes
  from the package and is left out.
  """
  @spec describe_refusal(term()) :: String.t()
  def describe_refusal({code, subject}) when is_atom(code) do
    if is_binary(subject) and Regex.match?(@shown, subject),
      do: "#{code} #{subject}",
      else: Atom.to_string(code)
  end

  def describe_refusal(code) when is_atom(code), do: Atom.to_string(code)
  def describe_refusal(_), do: "unreadable"
end
