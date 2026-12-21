defmodule TejenteWeb.Mcp.Definitions do
  @moduledoc """
  Where a tool is defined (ADR-096): one module per tool, with plain functions `schema/0` (its input),
  `description/0` (what `tools/list` says) and `help/0` (what `help` says). `Schemas` and
  `Help.Catalog` read the tools of this list from their module; `Router` registers them with it. The
  tools not listed here are still written in those files.
  """
  alias __MODULE__.{Trace, Whoami}

  @modules %{
    trace: Trace,
    whoami: Whoami
  }

  @doc "The definition module of each tool that has one."
  @spec modules() :: %{atom() => module()}
  def modules, do: @modules
end
