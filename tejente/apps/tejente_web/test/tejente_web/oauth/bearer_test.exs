defmodule TejenteWeb.OAuth.BearerTest do
  @moduledoc "OA1, OA5, OA7 (request 12): an OAuth token and an API key are two ways in to the same MCP."
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  alias Tejente.Networks.Memberships.Application.AddMember
  alias Tejente.Shared.Actor
  alias TejenteWeb.Test.{AuthHelpers, OAuthFlow}

  setup_all do
    real_connections()
    start_server()
  end

  defp member_of(network, actor_id \\ "laura") do
    user = AuthHelpers.create_user()

    :ok =
      AddMember.run(%{
        actor: Actor.system(),
        network: network,
        user_id: user.id,
        actor_id: actor_id,
        kind: :person,
        roles: [],
        admin: false
      })

    user
  end

  setup %{port: port} do
    network = create_network(unique("bear"))
    other = create_network(unique("bear-other"))
    outside = create_network(unique("bear-out"))
    user = member_of(network)
    _same_person_elsewhere = member_in(other, user)
    OAuthFlow.pilot([network, other])
    call = fn token, net, name, args -> call(port, token, net, name, args) end
    {:ok, network: network, other: other, outside: outside, user: user, call: call, port: port}
  end

  defp member_in(network, user, actor_id \\ "laura") do
    :ok =
      AddMember.run(%{
        actor: Actor.system(),
        network: network,
        user_id: user.id,
        actor_id: actor_id,
        kind: :person,
        roles: [],
        admin: false
      })
  end

  test "OA5 an OAuth token enters the MCP as the same kind of agent a key is, with the person's name",
       ctx do
    token = OAuthFlow.connect(ctx.user.email, ctx.network, "read")

    assert %{error?: false, body: who} =
             ctx.call.(token["access_token"], ctx.network, "whoami", %{})

    assert who["kind"] == "agent"
    assert who["network"] == ctx.network
    assert who["onBehalfOf"] == ctx.user.id
    assert who["actor"]["id"] == "laura"
    refute who["admin"]
    assert "knowledge.claim.read" in who["permissions"]
    refute "knowledge.claim.propose" in who["permissions"]

    # and reads work
    assert %{error?: false} =
             ctx.call.(token["access_token"], ctx.network, "search", %{"question" => "anything"})
  end

  test "OA5 a read token cannot write; a write token can, and decide only when ticked", ctx do
    read = OAuthFlow.connect(ctx.user.email, ctx.network, "read")["access_token"]
    write = OAuthFlow.connect(ctx.user.email, ctx.network, "read write")["access_token"]

    propose = %{
      "requestId" => unique("req"),
      "type" => "new",
      "area" => "projects",
      "text" => "Zone B limit is 0.41.",
      "source" => %{"location" => "drive://a", "excerpt" => "Zone B limit is 0.41."}
    }

    assert %{error?: true} = ctx.call.(read, ctx.network, "propose", propose)

    %{error?: false, body: who} = ctx.call.(write, ctx.network, "whoami", %{})
    assert "knowledge.claim.propose" in who["permissions"]
    refute "knowledge.claim.decide" in who["permissions"]

    decide = OAuthFlow.connect(ctx.user.email, ctx.network, "read write decide")["access_token"]
    %{error?: false, body: who} = ctx.call.(decide, ctx.network, "whoami", %{})
    assert "knowledge.claim.decide" in who["permissions"]
  end

  test "OA5 the admin scope opens the administration tools, but the membership admin flag still decides",
       ctx do
    token =
      OAuthFlow.connect(ctx.user.email, ctx.network, "read admin", scopes: ["read", "admin"])

    %{error?: false, body: who} = ctx.call.(token["access_token"], ctx.network, "whoami", %{})
    assert "networks.area.manage" in who["permissions"]
    # the person is not an admin of the network: the scope does not make them one
    assert who["admin"] == false

    plain = OAuthFlow.connect(ctx.user.email, ctx.network, "read")["access_token"]
    %{error?: false, body: who} = ctx.call.(plain, ctx.network, "whoami", %{})
    refute "networks.area.manage" in who["permissions"]
  end

  test "AK1 a full token follows its owner: it loses permissions when their roles shrink, and never has internal ones",
       ctx do
    previous = Application.get_env(:tejente_accounts, Tejente.Accounts.Authorization)

    Application.put_env(
      :tejente_accounts,
      Tejente.Accounts.Authorization,
      Keyword.merge(previous,
        roles: Map.put(previous[:roles], "triager", ~w(knowledge.claim.decide ops.outbox.manage)),
        implicit_permissions: ~w(knowledge.claim.read)
      )
    )

    on_exit(fn ->
      Application.put_env(:tejente_accounts, Tejente.Accounts.Authorization, previous)
    end)

    triager = AuthHelpers.create_user(["triager"])
    member_in(ctx.network, triager, "tria")

    token =
      OAuthFlow.connect(triager.email, ctx.network, "read full", scopes: ["read", "full"])[
        "access_token"
      ]

    %{error?: false, body: who} = ctx.call.(token, ctx.network, "whoami", %{})
    assert "knowledge.claim.decide" in who["permissions"]
    assert "knowledge.claim.read" in who["permissions"]
    refute "ops.outbox.manage" in who["permissions"]

    :ok =
      Tejente.Accounts.Users.Application.RevokeRole.run(%{
        user_id: triager.id,
        role: "triager",
        actor: Actor.system()
      })

    %{error?: false, body: who} = ctx.call.(token, ctx.network, "whoami", %{})
    refute "knowledge.claim.decide" in who["permissions"]
    assert "knowledge.claim.read" in who["permissions"]
  end

  test "OA5 an API key of the same person keeps entering while OAuth is on", ctx do
    key = member_key(ctx)
    assert %{error?: false, body: who} = ctx.call.(key, ctx.network, "whoami", %{})
    assert who["kind"] == "agent"
    assert String.starts_with?(key, "ak_")
  end

  defp member_key(ctx) do
    user = AuthHelpers.create_user(["admin"])
    member_in(ctx.network, user, "key-holder")

    conn =
      AuthHelpers.with_api_key_of(
        Plug.Test.conn(:get, "/"),
        user,
        Tejente.Knowledge.Shared.Application.Permissions.permissions(),
        ctx.network
      )

    token(conn)
  end

  test "OA7 a token is for the network it was issued for and no other, even a pilot one", ctx do
    token = OAuthFlow.connect(ctx.user.email, ctx.network, "read")["access_token"]

    assert %{status: 403} = rpc(ctx.port, token, ctx.other, "tools/list")
    assert %{status: 401} = rpc(ctx.port, token, ctx.outside, "tools/list")
    assert %{status: 200} = rpc(ctx.port, token, ctx.network, "tools/list")
  end

  test "OA1 a bad token, a made-up one and none at all are the same 401, with the way to get a token",
       ctx do
    for token <- ["not-a-token", String.duplicate("a", 86), nil] do
      assert %{status: 401, headers: headers} = rpc(ctx.port, token, ctx.network, "tools/list")
      challenge = for {"www-authenticate", v} <- headers, do: v
      assert [value] = challenge
      assert value =~ ~s(Bearer realm="api")

      assert value =~
               "resource_metadata=\"#{OAuthFlow.issuer()}/.well-known/oauth-protected-resource/n/#{ctx.network}/mcp\""
    end

    # a network outside the pilot offers no door
    assert %{status: 401, headers: headers} = rpc(ctx.port, nil, ctx.outside, "tools/list")
    [value] = for {"www-authenticate", v} <- headers, do: v
    refute value =~ "resource_metadata"
  end

  test "OA1 with no network in the pilot an OAuth token is refused everywhere", ctx do
    token = OAuthFlow.connect(ctx.user.email, ctx.network, "read")["access_token"]
    OAuthFlow.pilot([])
    assert %{status: 401} = rpc(ctx.port, token, ctx.network, "tools/list")
  end
end
