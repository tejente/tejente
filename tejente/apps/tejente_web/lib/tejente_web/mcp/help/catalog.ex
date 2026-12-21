defmodule TejenteWeb.Mcp.Help.Catalog do
  @moduledoc """
  The words of `help` (ADR-053), one entry per tool: what no schema says. A tool without an entry
  fails a test, and so does an example its schema would refuse. A tool with a module in `Definitions`
  (ADR-096) has its entry there; the others are written here.
  """
  import TejenteWeb.Mcp.Definitions.Entry
  alias TejenteWeb.Mcp.Definitions

  @rid rid()

  @doc "The entry of every tool."
  @spec entries() :: %{atom() => map()}
  def entries do
    Definitions.modules()
    |> Map.new(fn {tool, definition} -> {tool, definition.help()} end)
    |> Map.merge(coordination())
    |> Map.merge(administration())
  end

  defp coordination do
    %{}
  end

  defp administration do
    %{}
  end
end
