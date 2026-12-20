defmodule TejenteWeb.CustodyLimits do
  @moduledoc """
  What the delivery edge says about the size of a file (CU10, ADR-091): the maximum of the
  installation, the same the core checks, and how to send a file by upload link.
  """
  alias Tejente.Knowledge.Shared.Application.Deps

  @doc "The most bytes any area of this installation keeps (`TEJENTE_CUSTODY_MAX_MB`)."
  @spec max_bytes() :: pos_integer()
  def max_bytes, do: Deps.default_config().custody_max_bytes

  @doc "How to get an upload link, to end a refusal with."
  @spec by_link() :: String.t()
  def by_link do
    "call custody deposit with name, size and sha256 (no text or file), then PUT the bytes to " <>
      "the uploadUrl it answers, e.g. curl -T <file> <uploadUrl>; a link takes files of at most " <>
      "#{max_bytes()} bytes, or less if the area says so"
  end
end
