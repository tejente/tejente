defmodule TejenteWeb.Mcp.Schemas do
  @moduledoc """
  JSON Schemas of the tools (`tools/0` names them): closed objects
  (no actor, no state, no unknown field, MC2), mandatory `requestId` on writes.
  A tool with a module in `Definitions` (ADR-096) has its schema there; the others are written here.
  """

  import TejenteWeb.Mcp.Definitions.Fields
  alias TejenteWeb.Mcp.Definitions

  # Network administration (ADR-035): the `networks` use cases behind the admin screens, so a key of a
  # network admin can configure the network from MCP. The membership `admin` flag decides on every call.

  # The schema a tool validates its input with (ADR-049): the same map the Router advertises, so the
  # error a model reads and the contract it was given cannot drift apart.
  @builders %{}

  @doc "The names of every tool with an input schema."
  def tools, do: Map.keys(Definitions.modules()) ++ Map.keys(@builders)

  @doc "The input schema of `tool`, as advertised to the client."
  @spec input(atom()) :: map()
  def input(tool) do
    case Definitions.modules() do
      %{^tool => definition} -> definition.schema()
      _ -> apply(__MODULE__, Map.fetch!(@builders, tool), [])
    end
  end
end
