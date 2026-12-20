defmodule TejenteWeb.CustodyLimits do
  @moduledoc """
  What the delivery edge says about the size of a file (CU10, ADR-091): the maximum of the
  installation, the same the core checks, and how to send a file by upload link.
  """
  alias Tejente.Knowledge.Shared.Application.Deps

  @doc "The most bytes any area of this installation keeps (`TEJENTE_CUSTODY_MAX_MB`)."
  @spec max_bytes() :: pos_integer()
  def max_bytes, do: Deps.default_config().custody_max_bytes

  @doc "The part size: a file above it goes in parts (`TEJENTE_CUSTODY_CHUNK_MB`, ADR-092)."
  @spec chunk_bytes() :: pos_integer()
  def chunk_bytes, do: Deps.default_config().custody_chunk_bytes

  @doc "How many large transfers may run at once (`TEJENTE_CUSTODY_CONCURRENT_TRANSFERS`)."
  @spec concurrent_transfers() :: pos_integer()
  def concurrent_transfers, do: Deps.default_config().custody_concurrent_transfers

  @doc "How to get an upload link, to end a refusal with."
  @spec by_link() :: String.t()
  def by_link do
    "call custody deposit with name, size and sha256 (no text or file), then PUT the bytes to " <>
      "the uploadUrl it answers, e.g. curl -T <file> <uploadUrl>; a link takes files of at most " <>
      "#{max_bytes()} bytes, or less if the area says so" <> in_parts()
  end

  # Only an installation whose maximum is above the part size takes a file in parts.
  defp in_parts do
    if max_bytes() > chunk_bytes(),
      do:
        "; above #{chunk_bytes()} bytes the answer is a partUrl and a completeUrl instead, " <>
          "to send the file in parts",
      else: ""
  end
end
