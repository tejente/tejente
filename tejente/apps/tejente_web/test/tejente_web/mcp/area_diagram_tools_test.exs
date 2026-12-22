defmodule TejenteWeb.Mcp.AreaDiagramToolsTest do
  # `list_areas` and `pending` with `action: "diagram"` over MCP and the signed link that renders them
  # (DG13–DG17, ADR-090), in networks of simulation this test creates.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  alias Tejente.Accounts.ApiKeys.Application.{RevokeApiKey, UpdateApiKey}
  alias Tejente.Shared.Actor
  alias TejenteWeb.{Composition, Diagrams}
  alias TejenteWeb.Test.AuthHelpers

  @areas [
    %{
      "id" => "offers",
      "owner" => "role:partner",
      "description" => "Offers to clients.",
      "policy" => %{"level" => "open"}
    },
    %{
      "id" => "renewals",
      "parent" => "offers",
      "owner" => "role:partner",
      "policy" => %{"level" => "open"}
    },
    %{
      "id" => "payroll",
      "owner" => "role:partner",
      "description" => "Salaries of everybody.",
      "policy" => %{"level" => "open", "defaultVisibility" => "role:partner"}
    },
    %{
      "id" => "board",
      "owner" => "role:partner",
      "policy" => %{"level" => "open", "defaultVisibility" => "role:partner"}
    }
  ]

  @base ~w(knowledge.area.read knowledge.pending.read knowledge.claim.read knowledge.claim.propose
           knowledge.gap.report knowledge.work.read knowledge.work.write knowledge.handoff.read
           networks.member.read)

  setup_all do
    real_connections()
    start_server()
  end

  setup %{port: port} do
    network = create_network(unique("am"), @areas)

    people = %{
      "marta" =>
        person(network, "marta", ["role:partner"], @base ++ ~w(networks.area.manage), true),
      "pedro" => person(network, "pedro", ["role:employee"], @base),
      "noworks" =>
        person(network, "noworks", ["role:employee"], @base -- ~w(knowledge.work.read)),
      "none" => person(network, "none", ["role:employee"], ["knowledge.claim.read"])
    }

    tool = fn who, name, args -> call(port, people[who].token, network, name, args) end

    keys =
      Map.new(people, fn {name, p} ->
        %{body: body} = call(port, p.token, network, "whoami", %{})
        {name, body["id"]}
      end)

    assert %{error?: false} =
             tool.("marta", "manage_areas", %{
               "action" => "update",
               "areaId" => "payroll",
               "visibility" => "discoverable"
             })

    {:ok, tool: tool, port: port, network: network, people: people, keys: keys}
  end

  defp person(network, name, roles, permissions, admin \\ false) do
    user = AuthHelpers.create_user(["admin"])
    add_member(network, user, name, roles, admin)
    conn = AuthHelpers.with_api_key_of(Plug.Test.conn(:get, "/"), user, permissions, network)
    %{user: user, token: token(conn)}
  end

  defp ok(result) do
    assert %{error?: false, body: body} = result
    body
  end

  defp refused(result) do
    assert %{error?: true, body: %{"error" => error}} = result
    error["code"]
  end

  defp work!(ctx, area, title, extra \\ %{}) do
    args =
      Map.merge(
        %{
          "action" => "create",
          "requestId" => unique("w"),
          "area" => area,
          "title" => title
        },
        extra
      )

    ok(ctx.tool.("marta", "work", args))["workId"]
  end

  # the whole answer of the tool: the helper keeps only the text
  defp picture(ctx, who, name, args) do
    %{message: %{"result" => result}} =
      rpc(
        ctx.port,
        ctx.people[who].token,
        ctx.network,
        "tools/call",
        %{"name" => name, "arguments" => Map.put(args, "action", "diagram")},
        %{"mcp-name" => name}
      )

    refute result["isError"], inspect(result)
    refute Map.has_key?(result, "structuredContent")
    [%{"type" => "text", "text" => text}, image] = result["content"]
    assert %{"type" => "image", "mimeType" => "image/png", "data" => data} = image
    {Base.decode64!(data), JSON.decode!(text)}
  end

  defp open(ctx, url) do
    path = URI.parse(url).path
    address = String.to_charlist("http://127.0.0.1:#{ctx.port}#{path}")

    {:ok, {{_, status, _}, _, body}} =
      :httpc.request(:get, {address, []}, [], body_format: :binary)

    {status, body}
  end

  defp sheet(ctx, who, kind, params) do
    {:ok, member} =
      Tejente.Networks.Memberships.Application.ResolveMember.run(%{
        user_id: ctx.people[who].user.id,
        network: ctx.network
      })

    {:ok, key} = TejenteWeb.Listen.key(ctx.keys[who], ctx.people[who].user.id, ctx.network)
    assert %Actor{} = key
    {:ok, config, _} = Composition.load_config(ctx.network)

    deps =
      Composition.deps(ctx.network, config,
        caller: Composition.caller(member, key),
        acting: {member.actor.id, key}
      )

    session = %{deps: deps, member_id: member.actor.id, actor: key, network: ctx.network}
    {:ok, sheet} = Diagrams.sheet(session, kind, params, "en")
    sheet.svg
  end

  defp node_words(svg, key) do
    [_, body] = Regex.run(~r|<g data-node="#{key}"[^>]*>(.*?)</g>|s, svg)

    ~r|<text[^>]*>(.*?)</text>|s
    |> Regex.scan(body, capture: :all_but_first)
    |> Enum.map_join("\n", &hd/1)
  end

  defp keys_of(svg),
    do: ~r|data-node="([^"]*)"| |> Regex.scan(svg, capture: :all_but_first) |> Enum.map(&hd/1)

  test "DG13 both diagrams answer a PNG with its link; without action they answer as before",
       ctx do
    before = ok(ctx.tool.("pedro", "list_areas", %{}))
    waiting = ok(ctx.tool.("pedro", "pending", %{}))

    for name <- ["list_areas", "pending"] do
      {png, body} = picture(ctx, "pedro", name, %{})
      assert <<0x89, "PNG\r\n", 0x1A, "\n", _::binary>> = png
      assert body["url"] =~ "/n/#{ctx.network}/diagrams/"
      assert {:ok, at, 0} = DateTime.from_iso8601(body["expiresAt"])
      assert DateTime.diff(at, DateTime.utc_now()) in 290..300

      {es, _} = picture(ctx, "pedro", name, %{"language" => "es"})
      assert es != png

      assert refused(ctx.tool.("pedro", name, %{"action" => "diagram", "language" => "fr"})) ==
               "invalid_input"

      assert refused(ctx.tool.("pedro", name, %{"action" => "draw"})) == "invalid_input"
    end

    assert %{"areas" => [_ | _]} = before
    assert ok(ctx.tool.("pedro", "list_areas", %{})) == before
    assert ok(ctx.tool.("pedro", "pending", %{})) == waiting
  end

  test "DG13 without the permission of its tool the action is forbidden", ctx do
    for name <- ["list_areas", "pending"] do
      assert refused(ctx.tool.("none", name, %{"action" => "diagram"})) == "forbidden"
    end
  end

  test "DG15 a new work changes the next picture; without reading works it is not counted", ctx do
    work!(ctx, "offers", "Draft the offer")
    {first, _} = picture(ctx, "pedro", "list_areas", %{})
    before = sheet(ctx, "pedro", :areas, %{})
    assert node_words(before, "offers") =~ "1 open work"
    assert node_words(before, "offers") =~ "Owner: Partner"
    assert node_words(before, "offers") =~ "0 active claims · 0 open gaps"

    work!(ctx, "offers", "Call the client")
    {second, _} = picture(ctx, "pedro", "list_areas", %{})
    assert first != second
    assert node_words(sheet(ctx, "pedro", :areas, %{}), "offers") =~ "2 open works"

    refute sheet(ctx, "noworks", :areas, %{}) =~ "open work"
  end

  test "DG14 what the caller cannot read is neither drawn nor counted; a door is name and owner",
       ctx do
    work!(ctx, "board", "Decide the merger")
    work!(ctx, "payroll", "Pay in December")

    svg = sheet(ctx, "pedro", :areas, %{})
    assert Enum.sort(keys_of(svg)) == ~w(offers payroll renewals)
    refute svg =~ "board"
    refute svg =~ "Salaries"
    assert node_words(svg, "payroll") == "payroll\nOwner: Partner"
    assert svg =~ ~r|data-node="renewals" data-parent="offers"|

    marta = sheet(ctx, "marta", :areas, %{})
    assert node_words(marta, "board") =~ "1 open work"
    assert node_words(marta, "payroll") =~ "1 open work"
  end

  test "DG14 root and depth apply to the picture", ctx do
    assert keys_of(sheet(ctx, "pedro", :areas, %{root: "renewals"})) == ["renewals"]
    assert "renewals" not in keys_of(sheet(ctx, "pedro", :areas, %{depth: 0}))

    {all, _} = picture(ctx, "pedro", "list_areas", %{})
    {one, %{"url" => url}} = picture(ctx, "pedro", "list_areas", %{"root" => "renewals"})
    assert all != one
    assert {200, ^one} = open(ctx, url)

    for root <- ["board", "nowhere"] do
      assert refused(ctx.tool.("pedro", "list_areas", %{"action" => "diagram", "root" => root})) ==
               "not_found"
    end
  end

  test "DG16 the picture holds what pending lists for that key, with its filters", ctx do
    mine = work!(ctx, "offers", "Draft the offer", %{"assignees" => ["pedro"]})
    other = work!(ctx, "renewals", "Renew the contract", %{"assignees" => ["pedro"]})
    hers = work!(ctx, "offers", "Only for the partner", %{"assignees" => ["marta"]})

    listed = fn args ->
      ok(ctx.tool.("pedro", "pending", args))["groups"]
      |> Enum.flat_map(& &1["items"])
      |> Enum.map(& &1["id"])
    end

    drawn = fn params ->
      sheet(ctx, "pedro", :pending, params)
      |> keys_of()
      |> Enum.reject(&String.starts_with?(&1, "group-"))
    end

    assert drawn.(%{}) == listed.(%{})
    assert mine in drawn.(%{}) and other in drawn.(%{})
    refute hers in drawn.(%{})
    assert drawn.(%{area: "renewals"}) == listed.(%{"area" => "renewals"})
    assert drawn.(%{types: [:handoff]}) == listed.(%{"types" => ["handoff"]})
    assert drawn.(%{phase: "nothing"}) == []

    svg = sheet(ctx, "pedro", :pending, %{})
    refute svg =~ "Only for the partner"
    assert svg =~ "Draft the offer"

    # the limits of the list do not apply to the picture
    for field <- [%{"limit" => 1}, %{"summary" => true}] do
      args = Map.put(field, "action", "diagram")
      assert refused(ctx.tool.("pedro", "pending", args)) == "invalid_input"
    end

    assert refused(ctx.tool.("pedro", "pending", %{"action" => "diagram", "area" => "board"})) ==
             "area_not_found"
  end

  test "DG16 above a hundred the picture says how many are left out", ctx do
    for i <- 1..103, do: work!(ctx, "offers", "Task #{i}", %{"assignees" => ["pedro"]})

    svg = sheet(ctx, "pedro", :pending, %{})
    assert Enum.count(keys_of(svg), &String.starts_with?(&1, "work_")) == 100
    assert svg =~ ~r/more items are not shown/
    total = ok(ctx.tool.("pedro", "pending", %{"summary" => true}))["totals"]["total"]
    assert svg =~ "#{total - 100} more items are not shown"

    {png, _} = picture(ctx, "pedro", "pending", %{})
    assert <<0x89, "PNG", _::binary>> = png
  end

  test "DG17 each link draws for its own person and filters, and stops with the key", ctx do
    work!(ctx, "offers", "Draft the offer", %{"assignees" => ["pedro"]})
    work!(ctx, "renewals", "Renew the contract", %{"assignees" => ["pedro"]})

    {areas, %{"url" => areas_url}} = picture(ctx, "pedro", "list_areas", %{})

    {tray, %{"url" => tray_url}} =
      picture(ctx, "pedro", "pending", %{"area" => "renewals", "types" => ["work"]})

    {hers, _} = picture(ctx, "marta", "pending", %{})

    assert {200, ^areas} = open(ctx, areas_url)
    assert {200, ^tray} = open(ctx, tray_url)
    assert tray != hers

    # the key loses the permission of the tool
    :ok = update_key(ctx, "pedro", ["knowledge.claim.read"])

    for url <- [areas_url, tray_url] do
      assert {403, body} = open(ctx, url)
      assert %{"error" => %{"code" => "forbidden"}} = JSON.decode!(body)
    end

    :ok = update_key(ctx, "pedro", @base)
    assert {200, _} = open(ctx, areas_url)

    :ok = RevokeApiKey.run(%{id: ctx.keys["pedro"], actor: ctx.people["pedro"].user.actor})

    for url <- [areas_url, tray_url] do
      assert {403, body} = open(ctx, url)
      assert %{"error" => %{"code" => "invalid_link"}} = JSON.decode!(body)
    end
  end

  defp update_key(ctx, who, permissions) do
    case UpdateApiKey.run(%{
           id: ctx.keys[who],
           permissions: permissions,
           actor: ctx.people[who].user.actor
         }) do
      :ok -> :ok
      {:ok, _} -> :ok
    end
  end
end
