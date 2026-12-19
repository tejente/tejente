defmodule TejenteWeb.Mcp.SchemaKeysTest do
  # A tool schema and the keys `ToolKit` accepts are two lists that must not drift apart: a key the schema
  # advertises and the edge rejects as unknown is a bug the client cannot work around (work search `assignee`).
  use ExUnit.Case, async: true

  alias TejenteWeb.Mcp.{Schemas, ToolKit}

  for tool <- Schemas.tools(), {key, _} <- Schemas.input(tool).properties do
    key = to_string(key)

    test "every property of #{tool} is accepted by ToolKit: #{key}" do
      case ToolKit.input(%{unquote(key) => "x"}) do
        {:ok, _} -> :ok
        {:error, message} -> refute message == "unknown argument #{unquote(key)}"
      end
    end
  end
end
