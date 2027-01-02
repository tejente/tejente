defmodule TejenteWeb.Mcp.EntityWorkNoticeToolsTest do
  # EN35–EN38 (SPRINT-185): the works in progress that `entity search` warns of, as an MCP client gets them.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  @areas [%{"id" => "purchases", "owner" => "role:partner", "policy" => %{"level" => "open"}}]
  @sentence "Somebody is already on this. Read the work (work get) before acting, and do not repeat it."

  setup_all do
    real_connections()
    start_server()
  end

  setup %{port: port} do
    network = create_network(unique("ewn"), @areas)

    tokens = %{
      "marta" => member(network, "marta", :person, ["role:partner"]),
      "pedro" => member(network, "pedro", :person, ["role:employee"]),
      "plain" =>
        member(network, "plain", :person, ["role:employee"], [
          "knowledge.entity.read",
          "knowledge.claim.read"
        ])
    }

    w = %{port: port, network: network, tokens: tokens}

    ok(w, "marta", "entity", %{
      "action" => "types",
      "op" => "declare",
      "area" => "purchases",
      "name" => "supplier",
      "kind" => "generic"
    })

    for name <- ["Herrajes Vidal", "Maderas Vidal", "Vidrios Soler"] do
      ok(w, "pedro", "entity", %{
        "action" => "create",
        "area" => "purchases",
        "type" => "supplier",
        "name" => name
      })
    end

    %{"workId" => id} =
      ok(w, "marta", "work", %{
        "action" => "create",
        "area" => "purchases",
        "title" => "Order the hinges from Herrajes Vidal",
        "assignees" => ["marta"]
      })

    ok(w, "marta", "work", %{"action" => "update", "id" => id, "state" => "in_progress"})
    {:ok, w: w, work: id}
  end

  defp ok(w, who, tool, args) do
    args = Map.put(args, "requestId", unique("r"))
    assert %{error?: false, body: body} = call(w.port, w.tokens[who], w.network, tool, args)
    body
  end

  # the whole answer as it travels, byte for byte
  defp raw(w, who, fields) do
    params = %{"name" => "entity", "arguments" => Map.put(fields, "action", "search")}
    headers = %{"mcp-name" => "entity"}

    %{status: 200, body: body} =
      rpc(w.port, w.tokens[who], w.network, "tools/call", params, headers)

    body
  end

  defp search(w, who, fields),
    do: call(w.port, w.tokens[who], w.network, "entity", Map.put(fields, "action", "search")).body

  defp switch(value) do
    before = Application.get_env(:tejente_knowledge, :overrides)

    on_exit(fn ->
      if before,
        do: Application.put_env(:tejente_knowledge, :overrides, before),
        else: Application.delete_env(:tejente_knowledge, :overrides)
    end)

    overrides = (before || []) |> Map.new() |> Map.put(:entity_work_notice, value)
    Application.put_env(:tejente_knowledge, :overrides, overrides)
  end

  test "EN35 with the switch on the notice travels apart from the entities", %{w: w, work: id} do
    today = search(w, "pedro", %{"text" => "Herrajes Vidal"})
    switch(true)

    assert %{"worksInProgress" => notice} =
             found = search(w, "pedro", %{"text" => "Herrajes Vidal"})

    assert Map.delete(found, "worksInProgress") == today
    assert notice["notice"] == @sentence

    assert [
             %{
               "id" => ^id,
               "title" => "Order the hinges from Herrajes Vidal",
               "area" => "purchases",
               "heldBy" => [%{"by" => "marta", "agent" => agent}]
             } = shown
           ] = notice["works"]

    assert is_binary(agent)
    assert map_size(shown) == 4
  end

  test "EN36 the key that holds the work gets no notice of it", %{w: w} do
    today = raw(w, "marta", %{"text" => "Herrajes Vidal"})
    switch(true)
    assert raw(w, "marta", %{"text" => "Herrajes Vidal"}) == today
    assert raw(w, "pedro", %{"text" => "Herrajes Vidal"}) != today
  end

  test "EN37 a key that does not read works gets the answer of today, byte for byte", %{w: w} do
    today = raw(w, "plain", %{"text" => "Herrajes Vidal"})
    switch(true)
    assert raw(w, "plain", %{"text" => "Herrajes Vidal"}) == today
    refute today =~ "worksInProgress"
  end

  # The shape of the answer before this sprint, written by hand: the two sides of a comparison made by the same
  # code would change together.
  test "EN38 with the switch off the answer is the one of before, byte for byte", %{w: w} do
    body = raw(w, "pedro", %{"text" => "Herrajes Vidal"})
    %{"result" => %{"content" => [%{"text" => text}]}} = decoded(body)

    %{"entities" => [entity]} = JSON.decode!(text)

    assert text ==
             JSON.encode!(%{"entities" => [entity], "nextCursor" => nil, "total" => 1})

    switch(false)
    assert raw(w, "pedro", %{"text" => "Herrajes Vidal"}) == body
  end

  test "EN38 with the switch on and no match the answer is byte for byte the one of today", %{
    w: w
  } do
    searches = [
      %{},
      %{"text" => "Maderas Vidal"},
      %{"text" => "Nobody"},
      %{"name" => "Vidrios Soler"},
      %{"alias" => "Soler"},
      %{"area" => "purchases"},
      %{"type" => "supplier", "limit" => 1},
      %{"externalId" => "Vidal"}
    ]

    today = Enum.map(searches, &raw(w, "pedro", &1))
    switch(true)
    assert Enum.map(searches, &raw(w, "pedro", &1)) == today
  end

  defp decoded("{" <> _ = body), do: JSON.decode!(body)

  defp decoded(sse) do
    [data] = Regex.run(~r/^data: (.*)$/m, sse, capture: :all_but_first)
    JSON.decode!(data)
  end
end
