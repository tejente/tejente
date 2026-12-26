defmodule TejenteWeb.OAuth.ServerTest do
  @moduledoc "OA1, OA2, OA4, OA6 (request 12): the OAuth server, walked as an agent and a person walk it."
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers
  import Phoenix.ConnTest

  alias Tejente.Networks.Memberships.Application.AddMember
  alias Tejente.Shared.Actor
  alias TejenteWeb.Test.{AuthHelpers, OAuthFlow}

  @endpoint TejenteWeb.Endpoint

  setup_all do: real_connections()

  defp member_of(network) do
    user = AuthHelpers.create_user()

    :ok =
      AddMember.run(%{
        actor: Actor.system(),
        network: network,
        user_id: user.id,
        actor_id: "laura",
        kind: :person,
        roles: [],
        admin: false
      })

    user
  end

  defp setup_world(pilot_networks) do
    network = create_network(unique("oa"))
    other = create_network(unique("oa-other"))
    user = member_of(network)
    OAuthFlow.pilot(Enum.map(pilot_networks, & &1.(network)))
    %{network: network, other: other, user: user}
  end

  describe "off by default" do
    test "OA1 with no network in the pilot nothing exists" do
      OAuthFlow.pilot([])

      assert %{"error" => "not_found"} =
               build_conn()
               |> get("/.well-known/oauth-authorization-server")
               |> json_response(404)

      assert build_conn()
             |> get("/.well-known/oauth-protected-resource/n/any/mcp")
             |> json_response(404)

      assert build_conn() |> post("/oauth/register", %{}) |> json_response(404)

      assert build_conn()
             |> post("/oauth/token", %{"grant_type" => "authorization_code"})
             |> json_response(404)

      assert build_conn() |> get("/oauth/authorize") |> json_response(404)
    end
  end

  describe "discovery" do
    test "OA1 one authorization server, S256 only, and a resource per pilot network" do
      %{network: network, other: other} = setup_world([& &1])

      doc = build_conn() |> get("/.well-known/oauth-authorization-server") |> json_response(200)
      assert doc["issuer"] == OAuthFlow.issuer()
      assert doc["code_challenge_methods_supported"] == ["S256"]
      assert doc["response_types_supported"] == ["code"]
      assert doc["grant_types_supported"] == ["authorization_code", "refresh_token"]
      assert doc["token_endpoint_auth_methods_supported"] == ["none"]
      assert doc["authorization_endpoint"] == OAuthFlow.issuer() <> "/oauth/authorize"
      assert doc["registration_endpoint"] == OAuthFlow.issuer() <> "/oauth/register"

      resource =
        build_conn()
        |> get("/.well-known/oauth-protected-resource/n/#{network}/mcp")
        |> json_response(200)

      assert resource["resource"] == OAuthFlow.resource(network)
      assert resource["authorization_servers"] == [OAuthFlow.issuer()]

      assert build_conn()
             |> get("/.well-known/oauth-protected-resource/n/#{other}/mcp")
             |> json_response(404)
    end
  end

  describe "every network (TEJENTE_OAUTH_NETWORKS=*)" do
    alias TejenteWeb.OAuth.Pilot

    test "OA1 with `:all` every network publishes its resource, the address decides which, and a bad slug is 404" do
      network = create_network(unique("oa"))
      other = create_network(unique("oa-other"))
      OAuthFlow.pilot(:all)

      for n <- [network, other] do
        assert %{"resource" => resource} =
                 build_conn()
                 |> get("/.well-known/oauth-protected-resource/n/#{n}/mcp")
                 |> json_response(200)

        assert resource == OAuthFlow.resource(n)
        assert {:ok, ^n} = Pilot.network_of(resource)
      end

      assert :error = Pilot.network_of(OAuthFlow.issuer() <> "/n/otro-sitio/extra")
      assert :error = Pilot.network_of("https://elsewhere.example/n/#{network}/mcp")
      refute Pilot.enabled?("No Es Un Slug")
      refute Pilot.enabled?(nil)
      assert Pilot.any_enabled?()
    end
  end

  describe "registration" do
    test "OA6 a client registers as public, with PKCE, for the two grants only" do
      setup_world([& &1])

      conn =
        build_conn()
        |> Plug.Conn.put_req_header("content-type", "application/json")
        |> post(
          "/oauth/register",
          Jason.encode!(%{client_name: "Muse", redirect_uris: [OAuthFlow.redirect_uri()]})
        )

      body = json_response(conn, 201)
      assert body["token_endpoint_auth_method"] == "none"
      assert body["grant_types"] == ["authorization_code", "refresh_token"]
      assert body["redirect_uris"] == [OAuthFlow.redirect_uri()]
      assert body["client_name"] == "Muse"
      refute Map.has_key?(body, "client_secret")
    end

    test "OA6 redirect addresses that could steal a code are refused" do
      setup_world([& &1])

      for uri <- [
            "javascript:alert(1)",
            "http://evil.example/cb",
            "data:text/html,x",
            "https://u:p@x.example/cb",
            "https://x.example/cb#frag",
            "/relative"
          ] do
        conn =
          build_conn()
          |> Plug.Conn.put_req_header("content-type", "application/json")
          |> post("/oauth/register", Jason.encode!(%{client_name: "x", redirect_uris: [uri]}))

        assert %{"error" => "invalid_redirect_uri"} = json_response(conn, 400), uri
      end

      for ok <- [
            "https://app.example/cb",
            "http://127.0.0.1:8123/cb",
            "http://localhost/cb",
            "claude://oauth/callback"
          ] do
        conn =
          build_conn()
          |> Plug.Conn.put_req_header("content-type", "application/json")
          |> post("/oauth/register", Jason.encode!(%{client_name: "x", redirect_uris: [ok]}))

        assert json_response(conn, 201), ok
      end
    end

    test "OA6 a confidential client or another grant is not offered" do
      setup_world([& &1])

      for meta <- [
            %{token_endpoint_auth_method: "client_secret_basic"},
            %{grant_types: ["implicit"]},
            %{grant_types: ["password"]},
            # OA10: every client has it, none asks for it
            %{grant_types: ["revoke"]},
            %{grant_types: ["authorization_code", "revoke"]}
          ] do
        conn =
          build_conn()
          |> Plug.Conn.put_req_header("content-type", "application/json")
          |> post(
            "/oauth/register",
            Jason.encode!(Map.merge(%{redirect_uris: [OAuthFlow.redirect_uri()]}, meta))
          )

        assert %{"error" => "invalid_client_metadata"} = json_response(conn, 400)
      end
    end
  end

  describe "the authorization request is checked before anybody is asked" do
    test "OA6 an unknown client or an address it did not register gets a page, never a redirect" do
      %{network: network} = setup_world([& &1])
      client = OAuthFlow.register()
      v = OAuthFlow.verifier()

      conn = OAuthFlow.open(OAuthFlow.authorize_params(Ecto.UUID.generate(), network, v))
      assert html_response(conn, 400) =~ "No conocemos a este agente"

      conn = OAuthFlow.open(OAuthFlow.authorize_params("nope", network, v))
      assert html_response(conn, 400)

      conn =
        OAuthFlow.open(
          OAuthFlow.authorize_params(client, network, v, %{
            "redirect_uri" => "https://evil.example/cb"
          })
        )

      assert html_response(conn, 400) =~ "no es una de las que este agente registró"
      assert Plug.Conn.get_resp_header(conn, "location") == []
    end

    test "OA6 any other flaw goes back to the client as an OAuth error" do
      %{network: network, other: other} = setup_world([& &1])
      client = OAuthFlow.register()
      v = OAuthFlow.verifier()

      error = fn overrides ->
        conn = OAuthFlow.open(OAuthFlow.authorize_params(client, network, v, overrides))
        OAuthFlow.redirected(conn)
      end

      assert %{"error" => "invalid_request", "state" => "state-xyz"} =
               error.(%{"code_challenge_method" => "plain"})

      assert %{"error" => "invalid_request"} = error.(%{"code_challenge" => nil})
      assert %{"error" => "unsupported_response_type"} = error.(%{"response_type" => "token"})
      assert %{"error" => "invalid_target"} = error.(%{"resource" => OAuthFlow.resource(other)})
      assert %{"error" => "invalid_target"} = error.(%{"resource" => nil})
      assert %{"error" => "invalid_scope"} = error.(%{"scope" => "read superuser"})
      # the client does not get to ask for the scope that binds it to a network
      assert %{"error" => "invalid_scope"} = error.(%{"scope" => "net:#{other}"})
    end
  end

  describe "the person" do
    test "OA2 OA3 the PIN reaches only a member, and the page is the same for anybody else" do
      %{network: network, user: user} = setup_world([& &1])
      client = OAuthFlow.register()
      params = OAuthFlow.authorize_params(client, network, OAuthFlow.verifier())

      # a stranger: the same PIN page, no mail
      conn = OAuthFlow.open(params)
      stranger = AuthHelpers.create_user()
      conn = OAuthFlow.submit(conn, "/oauth/authorize/email", %{"email" => stranger.email})
      assert html_response(conn, 200) =~ "Escribe tu PIN"
      assert html_response(conn, 200) =~ "Si ese correo es de un miembro"
      refute_receive {:mail, _}, 200

      # a member: the same page, and a mail
      conn = OAuthFlow.open(params)
      conn = OAuthFlow.submit(conn, "/oauth/authorize/email", %{"email" => user.email})
      assert html_response(conn, 200) =~ "Escribe tu PIN"
      assert_receive {:mail, %{to: to, subject: subject, text: text}}, 2_000
      assert to == user.email and subject =~ network
      assert text =~ "dice ser «Muse»"
      assert text =~ ~r/Tu PIN: \d{6}/
    end

    test "OA2 a wrong PIN is refused with the same words, whoever it was for" do
      %{network: network, user: user} = setup_world([& &1])
      params = OAuthFlow.authorize_params(OAuthFlow.register(), network, OAuthFlow.verifier())

      conn = OAuthFlow.open(params)
      conn = OAuthFlow.submit(conn, "/oauth/authorize/email", %{"email" => user.email})
      pin = OAuthFlow.received_pin()
      wrong = if pin == "000000", do: "000001", else: "000000"

      conn = OAuthFlow.submit(conn, "/oauth/authorize/pin", %{"pin" => wrong})
      assert html_response(conn, 200) =~ "El PIN no es correcto o ha caducado"
      refute html_response(conn, 200) =~ "Permitir"
    end

    test "OA4 the consent names the agent as self-declared, the network and what it asks for; admin and full (AK1) are never pre-ticked" do
      %{network: network, user: user} = setup_world([& &1])
      client = OAuthFlow.register("<script>x</script>")
      v = OAuthFlow.verifier()

      params =
        OAuthFlow.authorize_params(client, network, v, %{"scope" => "read write admin full"})

      conn = OAuthFlow.open(params)
      conn = OAuthFlow.submit(conn, "/oauth/authorize/email", %{"email" => user.email})
      conn = OAuthFlow.submit(conn, "/oauth/authorize/pin", %{"pin" => OAuthFlow.received_pin()})
      html = html_response(conn, 200)

      assert html =~ "dice ser «&lt;script&gt;x&lt;/script&gt;»"
      refute html =~ "<script>x</script>"
      assert html =~ network
      assert html =~ user.email
      assert html =~ ~r/value="read" checked/
      assert html =~ ~r/value="write" checked/
      assert html =~ ~r/value="admin">/
      refute html =~ ~r/value="admin" checked/
      assert html =~ ~r/value="full">/
      refute html =~ ~r/value="full" checked/
      assert html =~ "cuando cambien tus roles"
      assert html =~ "solo si lo marcas tú"
    end
  end

  describe "the code and the token" do
    test "OA6 code + PKCE gives an access and a refresh token bound to the network, and the connection is recorded" do
      %{network: network, user: user} = setup_world([& &1])
      v = OAuthFlow.verifier()
      client = OAuthFlow.register()

      conn =
        OAuthFlow.walk(
          OAuthFlow.authorize_params(client, network, v, %{"scope" => "read write"}),
          user.email
        )

      assert %{"code" => code, "state" => "state-xyz"} = OAuthFlow.redirected(conn)
      assert hd(Plug.Conn.get_resp_header(conn, "location")) =~ OAuthFlow.redirect_uri()

      body = json_response(OAuthFlow.token(code, client, v), 200)
      assert body["token_type"] == "Bearer"
      assert is_binary(body["access_token"]) and is_binary(body["refresh_token"])
      assert body["expires_in"] in 3590..3600

      assert Enum.sort(String.split(body["scope"])) ==
               Enum.sort(["read", "write", "net:#{network}"])

      assert %{rows: [[1, "Muse", "oauth"]]} =
               Tejente.Accounts.Shared.Infrastructure.Repo.query!(
                 "SELECT count(*), max(client_name), max(via) FROM accounts.oauth_connections WHERE network_id = $1",
                 [network]
               )

      # the code works once
      assert %{"error" => _} = json_response(OAuthFlow.token(code, client, v), 400)
    end

    test "OA6 a wrong verifier gets no token" do
      %{network: network, user: user} = setup_world([& &1])
      v = OAuthFlow.verifier()
      client = OAuthFlow.register()
      conn = OAuthFlow.walk(OAuthFlow.authorize_params(client, network, v), user.email)
      %{"code" => code} = OAuthFlow.redirected(conn)

      assert %{"error" => _} =
               json_response(OAuthFlow.token(code, client, OAuthFlow.verifier()), 400)
    end

    test "OA6 the refresh token rotates, and no other grant is accepted" do
      %{network: network, user: user} = setup_world([& &1])
      first = OAuthFlow.connect(user.email, network)

      second = json_response(OAuthFlow.refresh(first["refresh_token"], first["client_id"]), 200)
      assert second["access_token"] != first["access_token"]
      assert second["refresh_token"] != first["refresh_token"]
      assert "net:#{network}" in String.split(second["scope"])

      for grant <- ["password", "client_credentials", "implicit", "revoke"] do
        conn =
          build_conn()
          |> post("/oauth/token", %{"grant_type" => grant, "client_id" => first["client_id"]})

        assert %{"error" => "unsupported_grant_type"} = json_response(conn, 400)
      end
    end

    test "OA4 admin is only in the token if the person ticked it; unticking a scope removes it" do
      %{network: network, user: user} = setup_world([& &1])

      without =
        OAuthFlow.connect(user.email, network, "read write admin full", scopes: ["read", "write"])

      assert Enum.sort(String.split(without["scope"])) ==
               Enum.sort(["read", "write", "net:#{network}"])

      with_admin =
        OAuthFlow.connect(user.email, network, "read admin full",
          scopes: ["read", "admin", "full"]
        )

      assert "admin" in String.split(with_admin["scope"])
      # AK1: full is in the token only because the person ticked it
      assert "full" in String.split(with_admin["scope"])
      refute "full" in String.split(without["scope"])
    end

    test "OA4 refusing, or ticking nothing, sends access_denied back" do
      %{network: network, user: user} = setup_world([& &1])
      params = OAuthFlow.authorize_params(OAuthFlow.register(), network, OAuthFlow.verifier())

      conn = OAuthFlow.walk(params, user.email, decision: "deny")
      assert %{"error" => "access_denied", "state" => "state-xyz"} = OAuthFlow.redirected(conn)

      conn = OAuthFlow.walk(params, user.email, scopes: [])
      assert %{"error" => "access_denied"} = OAuthFlow.redirected(conn)
    end
  end
end
