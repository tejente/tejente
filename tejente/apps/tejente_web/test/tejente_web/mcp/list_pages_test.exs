defmodule TejenteWeb.Mcp.ListPagesTest do
  # SPRINT-070 (PG1, PG2, PG6): the pages of the lists over MCP, on networks of simulation made here.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  alias TejenteWeb.Mcp.Definitions

  @admin ~w(
    knowledge.area.read
    knowledge.claim.read
    knowledge.document.read
    knowledge.document.write
    knowledge.handoff.read
    knowledge.handoff.write
    knowledge.claim.ingest
    networks.area.manage
    networks.member.manage
    networks.member.read
    networks.role.read
    networks.role.write
  )
  @areas for n <- 1..101,
             do: %{"id" => "area-#{n}", "owner" => "role:boss", "policy" => %{"level" => "open"}}

  setup_all do
    real_connections()
    use_disk_vault()
    start_server()
  end

  setup %{port: port} do
    network = create_network(unique("pages"), @areas)
    token = member(network, "root", :person, [], @admin, true)
    tool = fn name, args -> call(port, token, network, name, args) end
    {:ok, tool: tool, network: network}
  end

  defp ok(result) do
    assert %{error?: false, body: body} = result
    body
  end

  defp message(result) do
    assert %{error?: true, body: %{"error" => %{"message" => message}}} = result
    message
  end

  # `limit` 100 is one page, the cursor gives the rest, and `total` is what was walked
  defp walks!(tool, name, args, key, default) do
    page = ok(tool.(name, args))
    assert length(page[key]) == default

    first = ok(tool.(name, Map.put(args, "limit", 100)))
    assert length(first[key]) == 100
    assert %{"nextCursor" => cursor, "total" => total} = first

    rest = ok(tool.(name, Map.merge(args, %{"limit" => 100, "cursor" => cursor})))
    refute Map.has_key?(rest, "nextCursor")
    assert length(first[key]) + length(rest[key]) == total
    assert length(Enum.uniq(first[key] ++ rest[key])) == total

    for bad <- [0, 101] do
      assert message(tool.(name, Map.put(args, "limit", bad))) =~ "between 1 and 100"
    end

    total
  end

  test "PG1 PG2 role effective takes up to 100 areas, 20 by default", %{tool: tool} do
    assert walks!(tool, "role", %{"action" => "effective"}, "areas", 20) == 101
  end

  test "PG1 PG2 role list takes up to 100 roles, 20 by default", %{tool: tool} do
    for n <- 1..101 do
      ok(tool.("role", %{"action" => "create", "requestId" => unique("req"), "name" => "R #{n}"}))
    end

    assert walks!(tool, "role", %{"action" => "list"}, "roles", 20) >= 101
  end

  test "PG1 PG2 agent_key list takes up to 100 agents, 20 by default", %{
    tool: tool,
    network: network
  } do
    for n <- 1..100, do: member(network, "p#{n}")

    assert walks!(tool, "agent_key", %{"action" => "list"}, "agents", 20) == 101
  end

  test "PG2 custody list answers total over MCP", %{tool: tool} do
    for n <- 1..2 do
      ok(
        tool.("custody", %{
          "action" => "deposit",
          "requestId" => unique("req"),
          "area" => "area-1",
          "title" => "Minutes #{n}",
          "name" => "m.md",
          "text" => "Minutes #{n}."
        })
      )
    end

    assert %{"total" => 2, "documents" => [_], "nextCursor" => _} =
             ok(tool.("custody", %{"action" => "list", "limit" => 1}))
  end

  test "PG1 PG3 PG4 PG6 the schemas publish the maximum and the new cursors" do
    for tool <- ~w(work pending entity pointer access role workflow agent_key admin_log
                   list_claims custody explore handoff list_imports)a do
      assert %{maximum: 100, minimum: 1} = Definitions.input(tool).properties.limit
    end

    assert %{cursor: _} = Definitions.input(:handoff).properties
    assert %{cursor: _} = Definitions.input(:list_imports).properties
    assert %{maximum: 50} = Definitions.input(:search).properties.limit
  end

  test "PG6 help explains limit and cursor where they are new", %{tool: tool} do
    inbox = ok(tool.("help", %{"tool" => "handoff", "action" => "inbox"}))
    assert inspect(inbox) =~ "cursor"
    imports = ok(tool.("help", %{"tool" => "list_imports"}))
    assert inspect(imports) =~ "cursor"
  end
end
