defmodule TejenteWeb.Mcp.DiagramToolsTest do
  # `workflow diagram` and `workflow case-diagram` over MCP and the signed link that renders them
  # (DG1–DG12, ADR-090), in networks of simulation this test creates.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  alias Tejente.Accounts.ApiKeys.Application.RevokeApiKey
  alias Tejente.Accounts.ApiKeys.Application.UpdateApiKey
  alias Tejente.Knowledge.Shared.Infrastructure.Repo
  alias Tejente.Networks.Memberships.Application.{RemoveMember, RevokeRole, UpdateMember}
  alias Tejente.Shared.Actor
  alias TejenteWeb.{Composition, Diagrams, Endpoint, SignedLinks}
  alias TejenteWeb.Test.AuthHelpers

  @areas [
    %{"id" => "offers", "owner" => "role:partner", "policy" => %{"level" => "open"}},
    %{
      "id" => "secret",
      "owner" => "role:partner",
      "policy" => %{"level" => "open", "defaultVisibility" => "role:partner"}
    }
  ]

  @all ~w(knowledge.claim.read knowledge.claim.propose knowledge.claim.decide knowledge.work.read
          knowledge.work.write knowledge.workflow.read knowledge.workflow.write networks.member.read)

  setup_all do
    real_connections()
    use_disk_vault()
    start_server()
  end

  setup %{port: port} do
    network = create_network(unique("dg"), @areas)

    people = %{
      "marta" => person(network, "marta", ["role:partner"], @all),
      "pedro" => person(network, "pedro", ["role:employee"], @all),
      "old" => person(network, "old", ["role:employee"], ["knowledge.work.read"]),
      "reader" => person(network, "reader", ["role:employee"], ["knowledge.workflow.read"])
    }

    tool = fn who, name, args -> call(port, people[who].token, network, name, args) end

    keys =
      Map.new(people, fn {name, p} ->
        %{body: body} = call(port, p.token, network, "whoami", %{})
        {name, body["id"]}
      end)

    {:ok, tool: tool, port: port, network: network, people: people, keys: keys}
  end

  defp person(network, name, roles, permissions) do
    user = AuthHelpers.create_user()
    add_member(network, user, name, roles)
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

  defp phases(first) do
    [
      %{
        "name" => first,
        "responsible" => %{"person" => "marta"},
        "closes" => "A draft of the offer",
        "workTitle" => "Draft the offer for {case}",
        "next" => "Review"
      },
      %{
        "name" => "Review",
        "responsible" => %{"person" => "pedro"},
        "closes" => "Is it good to send?",
        "workTitle" => "Review the offer for {case}"
      }
    ]
  end

  defp approve(tool, version) do
    ok(
      tool.("marta", "decide", %{
        "requestId" => unique("d"),
        "ids" => [version],
        "action" => "approve"
      })
    )
  end

  defp workflow!(tool, area \\ "offers", first \\ "Draft") do
    created =
      ok(
        tool.("marta", "workflow", %{
          "action" => "create",
          "requestId" => unique("w"),
          "area" => area,
          "name" => "Proposals",
          "phases" => phases(first)
        })
      )

    approve(tool, created["versionId"])
    created["workflowId"]
  end

  defp start!(tool, name \\ "Acme"),
    do:
      ok(
        tool.("pedro", "workflow", %{
          "action" => "case-start",
          "requestId" => unique("s"),
          "area" => "offers",
          "name" => name
        })
      )

  # the whole answer of the tool: the helper keeps only the text
  defp picture(ctx, who, args) do
    %{message: %{"result" => result}} =
      rpc(
        ctx.port,
        ctx.people[who].token,
        ctx.network,
        "tools/call",
        %{"name" => "workflow", "arguments" => args},
        %{"mcp-name" => "workflow"}
      )

    refute result["isError"], inspect(result)
    refute Map.has_key?(result, "structuredContent")
    [%{"type" => "text", "text" => text}, image] = result["content"]
    assert %{"type" => "image", "mimeType" => "image/png", "data" => data} = image
    {Base.decode64!(data), JSON.decode!(text)}
  end

  defp diagram(ctx, who, args),
    do: picture(ctx, who, Map.put(args, "action", "diagram"))

  defp get(url) do
    path = URI.parse(url).path

    {:ok, {{_, status, _}, headers, body}} =
      :httpc.request(:get, {String.to_charlist(path |> local()), []}, [], body_format: :binary)

    {status, Map.new(headers, fn {k, v} -> {to_string(k), to_string(v)} end), body}
  end

  defp local(path), do: "http://127.0.0.1:#{Process.get(:port)}#{path}"

  defp open(ctx, url) do
    Process.put(:port, ctx.port)
    get(url)
  end

  defp svg(ctx, who, kind, params, language \\ "en") do
    {:ok, member} =
      Tejente.Networks.Memberships.Application.ResolveMember.run(%{
        user_id: ctx.people[who].user.id,
        network: ctx.network
      })

    key = %Actor{kind: :agent, id: ctx.keys[who], on_behalf_of: ctx.people[who].user.id}

    {:ok, key} =
      TejenteWeb.Listen.key(key.id, ctx.people[who].user.id, ctx.network)

    {:ok, config, _} = Composition.load_config(ctx.network)

    deps =
      Composition.deps(ctx.network, config,
        caller: Composition.caller(member, key),
        acting: {member.actor.id, key}
      )

    session = %{deps: deps, member_id: member.actor.id, actor: key, network: ctx.network}
    {:ok, sheet} = Diagrams.sheet(session, kind, params, language)
    sheet.svg
  end

  test "DG1 workflow diagram answers a PNG, its link and when it ends", ctx do
    id = workflow!(ctx.tool)

    for args <- [%{"id" => id}, %{"area" => "offers"}] do
      {png, body} = diagram(ctx, "pedro", args)
      assert <<0x89, "PNG\r\n", 0x1A, "\n", _::binary>> = png
      assert body["url"] =~ "/n/#{ctx.network}/diagrams/"
      assert {:ok, at, 0} = DateTime.from_iso8601(body["expiresAt"])
      assert DateTime.diff(at, DateTime.utc_now()) in 290..300
    end
  end

  test "DG1 an archived workflow is not drawn, and the answer says it is archived", ctx do
    id = workflow!(ctx.tool)

    ok(
      ctx.tool.("marta", "workflow", %{
        "action" => "archive",
        "requestId" => unique("x"),
        "id" => id,
        "reason" => "We work differently now."
      })
    )

    assert %{error?: true, body: %{"error" => error}} =
             ctx.tool.("marta", "workflow", %{"action" => "diagram", "id" => id})

    assert error["code"] == "not_found"
    assert error["message"] =~ "is archived"
    refute error["message"] =~ "no approved version"
  end

  test "DG1 a workflow with no approved version is not drawn", ctx do
    %{"workflowId" => id} =
      ok(
        ctx.tool.("pedro", "workflow", %{
          "action" => "create",
          "requestId" => unique("w"),
          "area" => "offers",
          "name" => "Proposals",
          "phases" => phases("Draft")
        })
      )

    assert refused(ctx.tool.("marta", "workflow", %{"action" => "diagram", "id" => id})) ==
             "not_found"
  end

  test "DG12 the next picture follows the approved version and nothing is stored", ctx do
    id = workflow!(ctx.tool)
    {first, _} = diagram(ctx, "pedro", %{"id" => id})

    %{"versionId" => v2} =
      ok(
        ctx.tool.("pedro", "workflow", %{
          "action" => "update",
          "requestId" => unique("u"),
          "id" => id,
          "phases" => phases("Outline")
        })
      )

    # what waits for its approval is not drawn
    refute svg(ctx, "marta", :workflow, %{id: id}) =~ "Outline"
    approve(ctx.tool, v2)
    assert svg(ctx, "pedro", :workflow, %{id: id}) =~ "Outline"

    {rows, files} = {counts(), pictures_on_disk()}
    {second, %{"url" => url}} = diagram(ctx, "pedro", %{"id" => id})
    assert {200, _, ^second} = open(ctx, url)
    assert first != second
    assert counts() == rows
    assert pictures_on_disk() == files
  end

  # where a render could leave a file behind
  defp pictures_on_disk do
    for dir <- [System.tmp_dir!(), File.cwd!()],
        file <- File.ls!(dir),
        Path.extname(file) in [".png", ".svg"],
        do: Path.join(dir, file)
  end

  # rows of every table of the product
  defp counts do
    %{rows: tables} =
      Repo.query!("""
      SELECT format('%I.%I', schemaname, tablename) FROM pg_tables
      WHERE schemaname IN ('accounts', 'networks', 'knowledge') ORDER BY 1
      """)

    for [table] <- tables, into: %{} do
      %{rows: [[n]]} = Repo.query!("SELECT count(*) FROM #{table}")
      {table, n}
    end
  end

  test "DG9 without the permission it is forbidden", ctx do
    id = workflow!(ctx.tool)
    %{"caseId" => case_id} = start!(ctx.tool)

    assert refused(ctx.tool.("old", "workflow", %{"action" => "diagram", "id" => id})) ==
             "forbidden"

    assert refused(ctx.tool.("old", "workflow", %{"action" => "case-diagram", "id" => case_id})) ==
             "forbidden"

    # the permissions of case-get: reading workflows is not enough
    assert refused(
             ctx.tool.("reader", "workflow", %{"action" => "case-diagram", "id" => case_id})
           ) == "forbidden"

    assert {_, _} = diagram(ctx, "reader", %{"id" => id})
  end

  test "DG9 an area or a case the actor does not see is not_found", ctx do
    id = workflow!(ctx.tool, "secret")

    %{"caseId" => case_id} =
      ok(
        ctx.tool.("marta", "workflow", %{
          "action" => "case-start",
          "requestId" => unique("s"),
          "area" => "secret",
          "name" => "Hidden"
        })
      )

    for args <- [
          %{"action" => "diagram", "id" => id},
          %{"action" => "diagram", "area" => "secret"},
          %{"action" => "diagram", "area" => "nowhere"},
          %{"action" => "diagram", "id" => "workflow_#{Ecto.UUID.generate()}"},
          %{"action" => "case-diagram", "id" => case_id},
          %{"action" => "case-diagram", "id" => "case_#{Ecto.UUID.generate()}"}
        ] do
      assert refused(ctx.tool.("pedro", "workflow", args)) == "not_found", inspect(args)
    end
  end

  test "DG2 case-diagram shows the case as it stands, with only what the caller sees", ctx do
    id = workflow!(ctx.tool)
    %{"caseId" => case_id, "workId" => work} = start!(ctx.tool)

    claim = fn who, area, text ->
      ok(
        ctx.tool.(who, "propose", %{
          "requestId" => unique("p"),
          "type" => "new",
          "area" => area,
          "text" => text,
          "source" => %{"location" => "drive://x", "excerpt" => text}
        })
      )["claimId"]
    end

    attach = fn who, claim_id ->
      ok(
        ctx.tool.(who, "workflow", %{
          "action" => "case-attach",
          "requestId" => unique("a"),
          "id" => case_id,
          "target" => %{"type" => "claim", "id" => claim_id}
        })
      )
    end

    attach.("marta", claim.("marta", "offers", "Offers are valid for thirty days."))
    attach.("marta", claim.("marta", "secret", "The margin is twelve percent."))

    ok(
      ctx.tool.("marta", "work", %{
        "action" => "close",
        "requestId" => unique("c"),
        "id" => work,
        "outcome" => "done",
        "reason" => "Drafted."
      })
    )

    # the case keeps the version it was born with
    %{"versionId" => v2} =
      ok(
        ctx.tool.("marta", "workflow", %{
          "action" => "update",
          "requestId" => unique("u"),
          "id" => id,
          "phases" => phases("Outline")
        })
      )

    approve(ctx.tool, v2)

    marta = svg(ctx, "marta", :case, %{id: case_id})
    pedro = svg(ctx, "pedro", :case, %{id: case_id})

    assert pedro =~ "Draft"
    refute pedro =~ "Outline"
    assert pedro =~ "Closed by marta"
    assert pedro =~ "In progress with pedro"
    assert pedro =~ ~s|data-current="Review"|
    assert pedro =~ "Claim: Offers are valid for thirty days."
    refute pedro =~ "margin"
    assert marta =~ "The margin is twelve percent."

    {png, %{"url" => url}} = picture(ctx, "pedro", %{"action" => "case-diagram", "id" => case_id})
    assert <<0x89, "PNG", _::binary>> = png
    assert {200, _, linked} = open(ctx, url)
    assert <<0x89, "PNG", _::binary>> = linked
  end

  # a network admin with every knowledge capability, to set up what the others are shown
  defp boss(ctx) do
    token = member(ctx.network, "boss", :person, ["role:partner"], nil, true)

    fn name, args ->
      ok(call(ctx.port, token, ctx.network, name, Map.put(args, "requestId", unique("b"))))
    end
  end

  defp attachments(ctx, case_id) do
    boss = boss(ctx)

    claim =
      boss.("propose", %{
        "type" => "new",
        "area" => "offers",
        "text" => "Offers are valid for thirty days.",
        "source" => %{"location" => "drive://x", "excerpt" => "thirty days"}
      })["claimId"]

    document =
      boss.("custody", %{
        "action" => "deposit",
        "area" => "offers",
        "title" => "Price list of the year",
        "name" => "prices.md",
        "text" => "Prices."
      })["documentId"]

    boss.("entity", %{
      "action" => "types",
      "op" => "declare",
      "area" => "offers",
      "name" => "ledger",
      "kind" => "generic"
    })

    entity =
      boss.("entity", %{
        "action" => "create",
        "area" => "offers",
        "type" => "ledger",
        "name" => "Offers ledger",
        "externalId" => "ledger-1"
      })["entityId"]

    pointer =
      boss.("pointer", %{
        "action" => "create",
        "area" => "offers",
        "name" => "Balance of offers",
        "description" => "Where the balance lives.",
        "destination" => entity,
        "procedure" => "Open the sheet and read the total."
      })["pointerId"]

    boss.("decide", %{"ids" => [pointer], "action" => "approve"})

    work =
      boss.("work", %{"action" => "create", "area" => "offers", "title" => "Call the client"})[
        "workId"
      ]

    gap =
      boss.("report_gap", %{
        "question" => "Who signs the offers?",
        "suggestedArea" => "offers"
      })["gapId"]

    for {type, id} <- [
          {"claim", claim},
          {"document", document},
          {"pointer", pointer},
          {"work", work},
          {"gap", gap},
          {"entity", entity}
        ] do
      boss.("workflow", %{
        "action" => "case-attach",
        "id" => case_id,
        "target" => %{"type" => type, "id" => id}
      })
    end
  end

  test "DG4 the title of an attachment takes the permission to read its kind", ctx do
    workflow!(ctx.tool)
    %{"caseId" => case_id} = start!(ctx.tool)
    attachments(ctx, case_id)

    :ok = update_key(ctx, "pedro", ["knowledge.workflow.read", "knowledge.work.read"])
    drawn = svg(ctx, "pedro", :case, %{id: case_id})
    assert drawn =~ "Claim: title not shown to this key"
    assert drawn =~ "Document: title not shown to this key"
    assert drawn =~ "Pointer: title not shown to this key"
    assert drawn =~ "Gap: title not shown to this key"
    assert drawn =~ "Entity: title not shown to this key"
    # the picture of a case takes `knowledge.work.read`, so a work is always named
    assert drawn =~ "Work: Call the client"

    reads = %{
      "knowledge.claim.explore" => "Gap: Who signs the offers?",
      "knowledge.entity.read" => "Entity: Offers ledger",
      "knowledge.claim.read" => "Claim: Offers are valid for thirty days.",
      "knowledge.document.read" => "Document: Price list of the year",
      "knowledge.pointer.read" => "Pointer: Balance of offers"
    }

    for {permission, line} <- reads do
      :ok =
        update_key(ctx, "pedro", ["knowledge.workflow.read", "knowledge.work.read", permission])

      drawn = svg(ctx, "pedro", :case, %{id: case_id})
      assert drawn =~ line

      for other <- Map.values(reads) -- [line], do: refute(drawn =~ other)
    end
  end

  test "DG4 without networks.member.read people are drawn by actor id", ctx do
    workflow!(ctx.tool)
    admin = AuthHelpers.create_user()
    add_member(ctx.network, admin, "root", [], true)

    {:ok, _} =
      UpdateMember.run(%{
        actor: admin.actor,
        network: ctx.network,
        actor_id: "marta",
        name: "Marta Vidal"
      })

    %{"caseId" => case_id} = start!(ctx.tool)
    assert svg(ctx, "pedro", :workflow, %{area: "offers"}) =~ "Responsible: Marta Vidal"
    assert svg(ctx, "pedro", :case, %{id: case_id}) =~ "Marta Vidal"

    :ok = update_key(ctx, "pedro", ["knowledge.workflow.read", "knowledge.work.read"])

    for drawn <- [
          svg(ctx, "pedro", :workflow, %{area: "offers"}),
          svg(ctx, "pedro", :case, %{id: case_id})
        ] do
      assert drawn =~ "Responsible: marta"
      refute drawn =~ "Marta Vidal"
    end
  end

  test "DG10 the link stops serving when its holder loses sight of the area", ctx do
    id = workflow!(ctx.tool, "secret")
    lee = person(ctx.network, "lee", ["role:partner"], @all)
    ctx = put_in(ctx.people["lee"], lee)

    %{"caseId" => case_id} =
      ok(
        ctx.tool.("marta", "workflow", %{
          "action" => "case-start",
          "requestId" => unique("s"),
          "area" => "secret",
          "name" => "Hidden"
        })
      )

    call_as_lee = fn name, args -> call(ctx.port, lee.token, ctx.network, name, args) end
    ctx = %{ctx | tool: fn "lee", name, args -> call_as_lee.(name, args) end}

    {_, %{"url" => url}} = diagram(ctx, "lee", %{"id" => id})

    {_, %{"url" => case_url}} =
      picture(ctx, "lee", %{"action" => "case-diagram", "id" => case_id})

    assert {200, _, _} = open(ctx, url)
    assert {200, _, _} = open(ctx, case_url)

    admin = AuthHelpers.create_user()
    add_member(ctx.network, admin, "root", [], true)

    {:ok, _} =
      RevokeRole.run(%{
        actor: admin.actor,
        network: ctx.network,
        actor_id: "lee",
        roles: ["role:partner"],
        request_id: unique("r")
      })

    for link <- [url, case_url] do
      assert {404, _, body} = open(ctx, link)
      assert %{"error" => %{"code" => "not_found"}} = JSON.decode!(body)
    end
  end

  test "DG10 the link serves the PNG inline, never cached", ctx do
    id = workflow!(ctx.tool)
    {png, %{"url" => url}} = diagram(ctx, "pedro", %{"area" => "offers"})
    assert id
    assert {200, headers, ^png} = open(ctx, url)
    assert headers["content-type"] == "image/png"
    assert headers["content-disposition"] == "inline"
    assert headers["x-content-type-options"] == "nosniff"
    assert headers["cache-control"] == "no-store"
  end

  test "DG10 a link that is expired, altered or of another network serves nothing", ctx do
    id = workflow!(ctx.tool)
    {_, %{"url" => url}} = diagram(ctx, "pedro", %{"id" => id})
    token = url |> String.split("/") |> List.last()

    {:ok, claims} = SignedLinks.verify(:diagram, token)

    old =
      Phoenix.Token.sign(Endpoint, "custody diagram", claims,
        signed_at: System.system_time(:second) - 301
      )

    other = create_network(unique("dg"), @areas)

    for path <- [
          "/n/#{ctx.network}/diagrams/#{old}",
          "/n/#{ctx.network}/diagrams/#{String.reverse(token)}",
          "/n/#{ctx.network}/diagrams/#{token}x",
          "/n/#{other}/diagrams/#{token}",
          # a link of another kind is not one of these
          URI.parse(SignedLinks.url(:download, ctx.network, claims)).path
          |> String.replace("/downloads/", "/diagrams/")
        ] do
      assert {403, _, body} = open(ctx, path)
      assert %{"error" => %{"code" => "invalid_link"}} = JSON.decode!(body)
    end
  end

  test "DG10 the link is checked again when it is opened", ctx do
    id = workflow!(ctx.tool)
    %{"caseId" => case_id} = start!(ctx.tool)
    {_, %{"url" => url}} = diagram(ctx, "pedro", %{"id" => id})

    {_, %{"url" => case_url}} =
      picture(ctx, "pedro", %{"action" => "case-diagram", "id" => case_id})

    assert {200, _, _} = open(ctx, url)

    # the key loses the permission
    :ok =
      update_key(ctx, "pedro", ["knowledge.work.read"])

    assert {403, _, body} = open(ctx, url)
    assert %{"error" => %{"code" => "forbidden"}} = JSON.decode!(body)
    assert {403, _, _} = open(ctx, case_url)

    :ok = update_key(ctx, "pedro", @all)
    assert {200, _, _} = open(ctx, url)

    :ok = RevokeApiKey.run(%{id: ctx.keys["pedro"], actor: ctx.people["pedro"].user.actor})
    assert {403, _, body} = open(ctx, url)
    assert %{"error" => %{"code" => "invalid_link"}} = JSON.decode!(body)
  end

  test "DG10 the link of somebody removed from the network serves nothing", ctx do
    id = workflow!(ctx.tool)
    {_, %{"url" => url}} = diagram(ctx, "pedro", %{"id" => id})
    admin = AuthHelpers.create_user()
    add_member(ctx.network, admin, "root", [], true)
    :ok = RemoveMember.run(%{actor: admin.actor, network: ctx.network, actor_id: "pedro"})
    assert {403, _, _} = open(ctx, url)
  end

  defp update_key(ctx, who, permissions) do
    result =
      UpdateApiKey.run(%{
        id: ctx.keys[who],
        permissions: permissions,
        actor: ctx.people[who].user.actor
      })

    case result do
      :ok -> :ok
      {:ok, _} -> :ok
      other -> other
    end
  end

  test "DG11 language es labels the picture, en is the default", ctx do
    id = workflow!(ctx.tool)
    {en, _} = diagram(ctx, "pedro", %{"id" => id})
    {also_en, _} = diagram(ctx, "pedro", %{"id" => id, "language" => "en"})
    {es, %{"url" => url}} = diagram(ctx, "pedro", %{"id" => id, "language" => "es"})

    assert en == also_en
    assert es != en
    assert {200, _, ^es} = open(ctx, url)
    assert svg(ctx, "pedro", :workflow, %{id: id}, "es") =~ "Responsable: marta"
    assert svg(ctx, "pedro", :workflow, %{id: id}) =~ "Responsible: marta"

    assert refused(
             ctx.tool.("pedro", "workflow", %{
               "action" => "diagram",
               "id" => id,
               "language" => "fr"
             })
           ) == "invalid_input"
  end
end
