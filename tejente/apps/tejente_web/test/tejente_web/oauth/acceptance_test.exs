defmodule TejenteWeb.OAuth.AcceptanceTest do
  @moduledoc """
  OA9 (request 12): the acceptance criterion, walked end to end over HTTP in networks this test creates (never
  a real one). An agent connects with only the person's e-mail and the PIN they type: no link, no pasted
  token; `whoami` confirms who it is and what it may do; an expired or exhausted PIN is refused; an API
  key keeps entering; a token for one network does not open another; revoking closes it.

  What it cannot prove is that Muse's own vault keeps the token out of the model's sight: that is a
  property of Muse's client. Here the client is a plain HTTP caller, and the test shows the server never
  puts the token in a page, a redirect, a log or a stored PIN.
  """
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog
  import TejenteWeb.Test.McpHelpers
  import Phoenix.ConnTest, only: [html_response: 2, json_response: 2]

  alias Tejente.Accounts.OAuth.{ListConnections, RevokeConnection}
  alias Tejente.Accounts.Shared.Infrastructure.Repo
  alias Tejente.Networks.Memberships.Application.AddMember
  alias Tejente.Shared.Actor
  alias TejenteWeb.Test.{AuthHelpers, OAuthFlow}

  @endpoint TejenteWeb.Endpoint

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
    test_network = create_network(unique("accept"))
    second = create_network(unique("accept-b"))
    ricardo = AuthHelpers.create_user()
    join(test_network, ricardo, "ricardo")
    join(second, ricardo, "ricardo")
    OAuthFlow.pilot([test_network, second])
    {:ok, net: test_network, second: second, ricardo: ricardo, port: port}
  end

  defp pin_page(params, email) do
    conn = OAuthFlow.open(params)
    assert html_response(conn, 200) =~ "Tu correo"
    conn = OAuthFlow.submit(conn, "/oauth/authorize/email", %{"email" => email})
    assert html_response(conn, 200) =~ "Escribe tu PIN"
    conn
  end

  defp params(ctx, scope \\ "read") do
    client = OAuthFlow.register("Muse")
    v = OAuthFlow.verifier()
    {client, v, OAuthFlow.authorize_params(client, ctx.net, v, %{"scope" => scope})}
  end

  test "OA9 a new agent connects with the e-mail and the PIN only, and whoami says who it is",
       ctx do
    log =
      capture_log(fn ->
        {client, v, params} = params(ctx)

        # 1. e-mail → the PIN arrives by mail, once, to the person
        pin_conn = pin_page(params, ctx.ricardo.email)
        assert_received {:mail, %{to: to, text: text}}
        assert to == ctx.ricardo.email
        assert text =~ "dice ser «Muse»"
        [_, pin] = Regex.run(~r/Tu PIN: (\d{6})/, text)

        # 2. the person types it: the consent names the agent as self-declared
        consent = OAuthFlow.submit(pin_conn, "/oauth/authorize/pin", %{"pin" => pin})
        html = html_response(consent, 200)
        assert html =~ "dice ser «Muse»"
        assert html =~ ctx.net
        refute html =~ "access_token"

        # 3. they allow it: the agent gets a code, never a token, in the redirect
        done =
          OAuthFlow.submit(consent, "/oauth/authorize/consent", %{
            "decision" => "approve",
            "scopes" => ["read"]
          })

        query = OAuthFlow.redirected(done)
        assert Map.keys(query) |> Enum.sort() == ["code", "state"]

        # 4. the agent trades the code, with its own verifier, for the token
        token = json_response(OAuthFlow.token(query["code"], client, v), 200)
        send(self(), {:token, token})
        send(self(), {:pin, pin})
      end)

    assert_received {:token, token}
    assert_received {:pin, pin}

    # whoami: identity and permissions, no admin
    %{error?: false, body: who} = call(ctx.port, token["access_token"], ctx.net, "whoami", %{})
    assert who["kind"] == "agent"
    assert who["network"] == ctx.net
    assert who["onBehalfOf"] == ctx.ricardo.id
    assert who["actor"]["id"] == "ricardo"
    assert who["admin"] == false
    assert "knowledge.claim.read" in who["permissions"]

    refute Enum.any?(
             who["permissions"],
             &(&1 in ["knowledge.claim.propose", "knowledge.claim.decide", "networks.area.manage"])
           )

    # nothing in clear: neither the PIN nor the token is in the log, and the PIN is stored only hashed
    refute log =~ pin
    refute log =~ token["access_token"]
    refute log =~ token["refresh_token"]

    assert %{rows: [[hash]]} =
             Repo.query!("SELECT pin_hash FROM accounts.oauth_pins WHERE email = $1", [
               ctx.ricardo.email
             ])

    refute hash == pin
    assert byte_size(hash) == 32
  end

  # Production logs at :info. At :debug Phoenix prints the parameters (filtered) and Ecto prints the queries
  # with their values, which Boruta fills with the code and the tokens it stores: debug is for a developer's
  # machine only, and what must hold there is that the request parameters are filtered.
  test "OA9 the PIN, the code, the verifier and the tokens reach no log at the level of production, and no parameter line at any",
       ctx do
    {client, v, params} = params(ctx)
    previous = Logger.level()
    Logger.configure(level: :debug)
    on_exit(fn -> Logger.configure(level: previous) end)

    walk = fn ->
      pin_conn = pin_page(params, ctx.ricardo.email)
      pin = OAuthFlow.received_pin()
      consent = OAuthFlow.submit(pin_conn, "/oauth/authorize/pin", %{"pin" => pin})

      done =
        OAuthFlow.submit(consent, "/oauth/authorize/consent", %{
          "decision" => "approve",
          "scopes" => ["read"]
        })

      code = OAuthFlow.redirected(done)["code"]
      token = json_response(OAuthFlow.token(code, client, v), 200)
      send(self(), {:secrets, [pin, code, v, token["access_token"], token["refresh_token"]]})
    end

    debug = capture_log([level: :debug], walk)
    assert_received {:secrets, secrets}

    assert debug =~ "Parameters"

    parameter_lines =
      debug
      |> String.split("\n")
      |> Enum.filter(&String.contains?(&1, "Parameters:"))
      |> Enum.join("\n")

    for {secret, i} <- Enum.with_index(secrets),
        do: refute(parameter_lines =~ secret, "secret #{i} reached a parameter line")

    # the walk again, as production logs it
    Logger.configure(level: :info)
    {client2, v2, params2} = params(ctx)

    info =
      capture_log([level: :info], fn ->
        pin_conn = pin_page(params2, ctx.ricardo.email)
        pin = OAuthFlow.received_pin()
        consent = OAuthFlow.submit(pin_conn, "/oauth/authorize/pin", %{"pin" => pin})

        done =
          OAuthFlow.submit(consent, "/oauth/authorize/consent", %{
            "decision" => "approve",
            "scopes" => ["read"]
          })

        code = OAuthFlow.redirected(done)["code"]
        token = json_response(OAuthFlow.token(code, client2, v2), 200)
        send(self(), {:secrets2, [pin, code, v2, token["access_token"], token["refresh_token"]]})
      end)

    assert_received {:secrets2, secrets2}

    for {secret, i} <- Enum.with_index(secrets2),
        do: refute(info =~ secret, "secret #{i} reached the log")
  end

  test "OA9 an expired PIN is refused, even if it was right", ctx do
    {_client, _v, params} = params(ctx)
    pin_conn = pin_page(params, ctx.ricardo.email)
    pin = OAuthFlow.received_pin()
    %{"request_id" => id} = OAuthFlow.fields(pin_conn)

    Repo.query!(
      "UPDATE accounts.oauth_pins SET expires_at = now() - interval '1 minute' WHERE id = $1",
      [
        Ecto.UUID.dump!(id)
      ]
    )

    conn = OAuthFlow.submit(pin_conn, "/oauth/authorize/pin", %{"pin" => pin})
    html = html_response(conn, 200)
    assert html =~ "El PIN no es correcto o ha caducado"
    refute html =~ "Permitir"
  end

  test "OA9 five wrong PINs close the request: the right one no longer opens it", ctx do
    {_client, _v, params} = params(ctx)
    pin_conn = pin_page(params, ctx.ricardo.email)
    pin = OAuthFlow.received_pin()
    wrong = if pin == "000000", do: "000001", else: "000000"

    for _ <- 1..5 do
      conn = OAuthFlow.submit(pin_conn, "/oauth/authorize/pin", %{"pin" => wrong})
      assert html_response(conn, 200) =~ "El PIN no es correcto"
    end

    conn = OAuthFlow.submit(pin_conn, "/oauth/authorize/pin", %{"pin" => pin})
    assert html_response(conn, 200) =~ "El PIN no es correcto o ha caducado"
  end

  test "OA9 the PIN of somebody who is not in the network never exists: no mail, same page, nothing to try",
       ctx do
    {_client, _v, params} = params(ctx)
    stranger = AuthHelpers.create_user()

    conn = pin_page(params, stranger.email)
    refute_received {:mail, _}
    %{"request_id" => id} = OAuthFlow.fields(conn)

    for guess <- ["000000", "123456", "999999"] do
      c = OAuthFlow.submit(conn, "/oauth/authorize/pin", %{"pin" => guess})
      assert html_response(c, 200) =~ "El PIN no es correcto o ha caducado"
    end

    assert %{rows: [[0]]} =
             Repo.query!("SELECT count(*) FROM accounts.oauth_pins WHERE id = $1", [
               Ecto.UUID.dump!(id)
             ])
  end

  test "OA9 an API key keeps entering, a token for one network opens no other, and revoking closes it",
       ctx do
    token = OAuthFlow.connect(ctx.ricardo.email, ctx.net, "read")["access_token"]

    # an existing API key of the same network still works with OAuth on
    admin = AuthHelpers.create_user(["admin"])
    join(ctx.net, admin, "key-holder")

    key =
      Plug.Test.conn(:get, "/")
      |> AuthHelpers.with_api_key_of(
        admin,
        Tejente.Knowledge.Shared.Application.Permissions.permissions(),
        ctx.net
      )
      |> token()

    assert %{error?: false} = call(ctx.port, key, ctx.net, "whoami", %{})

    # the token is for its network and no other
    assert %{status: 200} = rpc(ctx.port, token, ctx.net, "tools/list")
    assert %{status: 403} = rpc(ctx.port, token, ctx.second, "tools/list")

    # revoking the agent closes it at once, and the key is not touched
    {:ok, [connection]} = ListConnections.run(%{user_id: ctx.ricardo.id, network: ctx.net})
    {:ok, _} = RevokeConnection.run(%{user_id: ctx.ricardo.id, connection_id: connection.id})

    assert %{status: 401} = rpc(ctx.port, token, ctx.net, "tools/list")
    assert %{error?: false} = call(ctx.port, key, ctx.net, "whoami", %{})
  end

  test "OA9 admin only if the person ticks it, and what they untick is not in the token", ctx do
    {client, v, params} = params(ctx, "read write admin")

    pin_conn = pin_page(params, ctx.ricardo.email)

    consent =
      OAuthFlow.submit(pin_conn, "/oauth/authorize/pin", %{"pin" => OAuthFlow.received_pin()})

    html = html_response(consent, 200)
    refute html =~ ~r/value="admin" checked/

    done =
      OAuthFlow.submit(consent, "/oauth/authorize/consent", %{
        "decision" => "approve",
        "scopes" => ["read"]
      })

    token = json_response(OAuthFlow.token(OAuthFlow.redirected(done)["code"], client, v), 200)

    assert Enum.sort(String.split(token["scope"])) == Enum.sort(["read", "net:#{ctx.net}"])
  end
end
