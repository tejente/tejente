defmodule TejenteWeb.OAuth.RevocationTest do
  @moduledoc "OA8 (request 12): every connection is recorded and one agent is revoked without touching the rest."
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers
  import Phoenix.ConnTest, only: [json_response: 2]

  @endpoint TejenteWeb.Endpoint

  alias Tejente.Accounts.OAuth.{ListConnections, RevokeConnection}
  alias Tejente.Networks.Memberships.Application.AddMember
  alias Tejente.Shared.Actor
  alias TejenteWeb.Test.{AuthHelpers, OAuthFlow}

  setup_all do
    real_connections()
    start_server()
  end

  defp join(network, user, actor_id) do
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

  setup %{port: port} do
    # one address is mailed a few PINs an hour, and every test comes from the same one
    Tejente.Accounts.Shared.Infrastructure.Repo.query!("DELETE FROM accounts.oauth_pins", [])
    a = create_network(unique("rev-a"))
    b = create_network(unique("rev-b"))
    user = AuthHelpers.create_user()
    join(a, user, "laura")
    join(b, user, "laura")
    OAuthFlow.pilot([a, b])
    {:ok, a: a, b: b, user: user, port: port}
  end

  defp whoami_status(port, token, network), do: rpc(port, token, network, "tools/list").status

  defp connections(user, network) do
    {:ok, list} = ListConnections.run(%{user_id: user.id, network: network})
    list
  end

  test "OA8 each connection is listed with the agent as it called itself, how it came in and when it was used",
       ctx do
    token = OAuthFlow.connect(ctx.user.email, ctx.a, "read write")

    assert [c] = connections(ctx.user, ctx.a)
    assert c.client_name == "Muse"
    assert c.via == "oauth"
    assert Enum.sort(c.scopes) == ["read", "write"]
    assert is_nil(c.revoked_at) and is_nil(c.last_used_at)

    assert 200 == whoami_status(ctx.port, token["access_token"], ctx.a)
    assert [%{last_used_at: %DateTime{}}] = connections(ctx.user, ctx.a)
    # nothing of the other network
    assert connections(ctx.user, ctx.b) == []
  end

  test "OA8 revoking an agent closes its access token and its refresh token at once", ctx do
    token = OAuthFlow.connect(ctx.user.email, ctx.a, "read")
    assert 200 == whoami_status(ctx.port, token["access_token"], ctx.a)

    [c] = connections(ctx.user, ctx.a)

    assert {:ok, %{client_name: "Muse", network: network}} =
             RevokeConnection.run(%{user_id: ctx.user.id, connection_id: c.id})

    assert network == ctx.a

    assert 401 == whoami_status(ctx.port, token["access_token"], ctx.a)

    # the refresh token does not bring it back
    assert %{"error" => _} =
             json_response(OAuthFlow.refresh(token["refresh_token"], token["client_id"]), 400)

    assert [%{revoked_at: %DateTime{}}] = connections(ctx.user, ctx.a)
    # revoking twice is harmless
    assert {:ok, _} = RevokeConnection.run(%{user_id: ctx.user.id, connection_id: c.id})
  end

  test "OA8 the person's other agents, and the same agent in another network, keep entering",
       ctx do
    muse = OAuthFlow.connect(ctx.user.email, ctx.a, "read")

    other_agent =
      OAuthFlow.connect(ctx.user.email, ctx.a, "read", client: OAuthFlow.register("Otro agente"))

    muse_in_b = OAuthFlow.connect(ctx.user.email, ctx.b, "read", client: muse["client_id"])

    muse_row = Enum.find(connections(ctx.user, ctx.a), &(&1.client_name == "Muse"))
    {:ok, _} = RevokeConnection.run(%{user_id: ctx.user.id, connection_id: muse_row.id})

    assert 401 == whoami_status(ctx.port, muse["access_token"], ctx.a)
    assert 200 == whoami_status(ctx.port, other_agent["access_token"], ctx.a)
    assert 200 == whoami_status(ctx.port, muse_in_b["access_token"], ctx.b)
  end

  test "OA8 only the person's own connections are found: somebody else cannot revoke or list them",
       ctx do
    OAuthFlow.connect(ctx.user.email, ctx.a, "read")
    [c] = connections(ctx.user, ctx.a)

    stranger = AuthHelpers.create_user()

    assert {:error, :not_found} =
             RevokeConnection.run(%{user_id: stranger.id, connection_id: c.id})

    assert {:error, :not_found} =
             RevokeConnection.run(%{user_id: ctx.user.id, connection_id: Ecto.UUID.generate()})

    assert connections(stranger, ctx.a) == []
    assert [%{revoked_at: nil}] = connections(ctx.user, ctx.a)
  end

  # OA10: the agent hands a token back itself, with a client registered as an MCP client registers
  defp assert_closed(ctx, token, network) do
    assert 401 == whoami_status(ctx.port, token["access_token"], network)

    assert %{"error" => _} =
             json_response(OAuthFlow.refresh(token["refresh_token"], token["client_id"]), 400)
  end

  test "OA10 an agent revokes its token by the access value: neither value works after", ctx do
    token = OAuthFlow.connect(ctx.user.email, ctx.a, "read")
    assert 200 == whoami_status(ctx.port, token["access_token"], ctx.a)

    assert OAuthFlow.revoke(token["access_token"], token["client_id"]).status == 200

    assert_closed(ctx, token, ctx.a)
  end

  test "OA10 an agent revokes its token by the refresh value: neither value works after", ctx do
    token = OAuthFlow.connect(ctx.user.email, ctx.a, "read")
    hint = %{"token_type_hint" => "refresh_token"}

    assert OAuthFlow.revoke(token["refresh_token"], token["client_id"], hint).status == 200

    assert_closed(ctx, token, ctx.a)
  end

  test "OA10 an unknown token answers 200, and an unknown client does not", ctx do
    client = OAuthFlow.register()
    assert OAuthFlow.revoke("no-such-token", client).status == 200

    token = OAuthFlow.connect(ctx.user.email, ctx.a, "read")
    conn = OAuthFlow.revoke(token["access_token"], Ecto.UUID.generate())
    assert %{"error" => "invalid_client"} = json_response(conn, 401)
    assert 200 == whoami_status(ctx.port, token["access_token"], ctx.a)
  end

  test "OA10 revoking leaves the person's other agents, and the same agent in another network",
       ctx do
    muse = OAuthFlow.connect(ctx.user.email, ctx.a, "read")

    other_agent =
      OAuthFlow.connect(ctx.user.email, ctx.a, "read", client: OAuthFlow.register("Otro agente"))

    muse_in_b = OAuthFlow.connect(ctx.user.email, ctx.b, "read", client: muse["client_id"])

    assert OAuthFlow.revoke(muse["access_token"], muse["client_id"]).status == 200

    assert_closed(ctx, muse, ctx.a)
    assert 200 == whoami_status(ctx.port, other_agent["access_token"], ctx.a)
    assert 200 == whoami_status(ctx.port, muse_in_b["access_token"], ctx.b)
  end

  test "OA8 what the agent does is attributed to its connection and marked as OAuth", ctx do
    token = OAuthFlow.connect(ctx.user.email, ctx.a, "read")

    %{error?: false, body: who} = call(ctx.port, token["access_token"], ctx.a, "whoami", %{})
    [c] = connections(ctx.user, ctx.a)
    assert who["id"] == c.id
    assert who["onBehalfOf"] == ctx.user.id
  end

  test "OA6 registration is limited while the table fills: past the hourly cap it answers 429",
       _ctx do
    config = Application.get_env(:tejente_accounts, Tejente.Accounts.OAuth)
    on_exit(fn -> Application.put_env(:tejente_accounts, Tejente.Accounts.OAuth, config) end)

    room = Tejente.Accounts.OAuth.RegistrationLimit.recent() + 2

    Application.put_env(
      :tejente_accounts,
      Tejente.Accounts.OAuth,
      Keyword.put(config, :registrations_per_hour, room)
    )

    register = fn ->
      Phoenix.ConnTest.build_conn()
      |> Plug.Conn.put_req_header("content-type", "application/json")
      |> Phoenix.ConnTest.post(
        "/oauth/register",
        Jason.encode!(%{client_name: "x", redirect_uris: [OAuthFlow.redirect_uri()]})
      )
    end

    assert register.().status == 201
    assert register.().status == 201
    assert %{"error" => "temporarily_unavailable"} = json_response(register.(), 429)
  end
end
