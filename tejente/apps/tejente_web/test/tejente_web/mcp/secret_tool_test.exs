defmodule TejenteWeb.Mcp.SecretToolTest do
  # The `secret` tool (OS32, OS33, ADR-104): an agent asks, a person pastes, the requester reads it on the
  # web. No answer of the tool holds a secret or a way to read one.
  use ExUnit.Case, async: false

  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import TejenteWeb.Test.McpHelpers

  alias Tejente.Knowledge.Shared.Infrastructure.Repo
  alias TejenteWeb.ApiKeyProfiles
  alias TejenteWeb.Test.AuthHelpers

  @endpoint TejenteWeb.Endpoint

  @plaintext "correct-horse BatteryStaple 93!x"
  @read "knowledge.secret.read"
  @write "knowledge.secret.write"

  defmodule CaptureMail do
    @moduledoc false
    @behaviour TejenteWeb.Mail

    @impl true
    def deliver(message, config) do
      send(config[:notify], {:mail, message})
      :ok
    end
  end

  setup_all do
    real_connections()
    use_disk_vault()
    start_server()
  end

  setup %{port: port} do
    network = create_network(unique("sec"), areas())
    previous = Application.get_env(:tejente_web, TejenteWeb.Mail)

    Application.put_env(:tejente_web, TejenteWeb.Mail,
      adapter: CaptureMail,
      public_url: "http://localhost",
      notify: self()
    )

    on_exit(fn ->
      if previous,
        do: Application.put_env(:tejente_web, TejenteWeb.Mail, previous),
        else: Application.delete_env(:tejente_web, TejenteWeb.Mail)
    end)

    user = AuthHelpers.create_user()
    add_member(network, user, "ana")
    admin = AuthHelpers.create_user()
    add_member(network, admin, "root", [], true)

    key = fn who, permissions ->
      token(AuthHelpers.with_api_key_of(Plug.Test.conn(:get, "/"), who, permissions, network))
    end

    tokens = %{
      "ana" => key.(user, [@read, @write]),
      "reader" => key.(user, [@read]),
      "writer" => key.(user, [@write]),
      "blind" => key.(user, ["knowledge.claim.read"]),
      "root" => key.(admin, [@read, @write])
    }

    secret = fn who, args ->
      call(port, Map.fetch!(tokens, who), network, "secret", args)
    end

    browser =
      Phoenix.ConnTest.init_test_session(build_conn(), %{"user_token" => user.token})

    {:ok,
     secret: secret, tokens: tokens, network: network, port: port, browser: browser, ana: user}
  end

  defp request(secret, extra \\ %{}, who \\ "ana") do
    secret.(
      who,
      Map.merge(
        %{
          "action" => "request",
          "subject" => "Router password",
          "email" => "guest@example.com"
        },
        extra
      )
    )
  end

  defp token_of(url),
    do: url |> String.split("#") |> List.last() |> String.split(".") |> List.last()

  defp paste(network, token) do
    post_paste = fn path, body ->
      post(
        build_conn(),
        "/s/paste/" <> path,
        Map.merge(%{"network" => network, "token" => token}, body)
      )
    end

    page = html_response(post_paste.("open", %{}), 200)
    assert json_response(post_paste.("pin", %{}), 200)
    assert_receive {:mail, message}, 2000
    [_, pin] = Regex.run(~r/\b(\d{6})\b/, message.text)
    body = %{"secret_value" => @plaintext, "pin" => pin}
    assert json_response(post_paste.("submit", body), 200)
    page
  end

  test "OS32 an agent asks, a person pastes with the PIN and the requester reads it once on the web",
       %{secret: secret, network: network, browser: browser} do
    assert %{error?: false, body: asked} = request(secret)
    assert Enum.sort(Map.keys(asked)) == ~w(expiresAt pasteUrl secretId)
    assert asked["pasteUrl"] =~ "/s/paste##{network}."

    page = paste(network, token_of(asked["pasteUrl"]))
    assert page =~ "agente"

    assert %{error?: false, body: listed} = secret.("ana", %{"action" => "list"})
    assert [%{"state" => "pasted", "kind" => "request"}] = listed["secrets"]

    {:ok, view, html} = live(browser, "/n/#{network}/secrets")
    refute html =~ @plaintext
    render_hook(view, "reveal", %{"id" => asked["secretId"]})
    assert_reply view, %{ok: true, content: @plaintext}
    render_hook(view, "reveal", %{"id" => asked["secretId"]})
    assert_reply view, %{ok: false}

    assert %{error?: false, body: %{"secrets" => [%{"state" => "revealed"}]}} =
             secret.("ana", %{"action" => "list"})
  end

  test "OS32 no answer of any action holds a secret or a way to read one", %{
    secret: secret,
    network: network
  } do
    %{body: asked} = request(secret)
    token = token_of(asked["pasteUrl"])
    paste(network, token)
    %{body: waiting} = request(secret, %{"subject" => "Second"})

    answers = [
      secret.("ana", %{"action" => "list"}),
      secret.("ana", %{"action" => "list", "limit" => 1}),
      secret.("ana", %{"action" => "cancel", "secretId" => asked["secretId"]}),
      secret.("ana", %{"action" => "cancel", "secretId" => waiting["secretId"]}),
      secret.("ana", %{"action" => "cancel", "secretId" => waiting["secretId"]}),
      secret.("ana", %{"action" => "reveal", "secretId" => asked["secretId"]}),
      secret.("ana", %{"action" => "get", "secretId" => asked["secretId"]})
    ]

    %{rows: [[sealed]]} =
      Repo.query!("SELECT ciphertext FROM knowledge.secret_requests WHERE state = 'pasted'")

    for answer <- answers do
      text = JSON.encode!(answer.body)

      for hidden <- [
            @plaintext,
            token,
            token_of(waiting["pasteUrl"]),
            Base.encode64(sealed),
            Base.url_encode64(sealed, padding: false),
            "pasteUrl",
            "/s/paste",
            "/s#"
          ] do
        refute text =~ hidden, "#{inspect(answer)} holds #{hidden}"
      end
    end

    assert [false, false, true, false, true, true, true] = Enum.map(answers, & &1.error?)
    assert %{error?: true} = secret.("ana", %{"action" => "reveal"})
  end

  test "OS32 the list holds only the person's, without links or content", %{secret: secret} do
    request(secret)
    assert %{body: %{"secrets" => [item], "total" => 1}} = secret.("ana", %{"action" => "list"})

    assert Enum.sort(Map.keys(item)) ==
             ~w(createdAt expiresAt kind recipientEmail secretId state subject)

    assert %{body: %{"secrets" => [], "total" => 0}} = secret.("root", %{"action" => "list"})

    assert %{error?: true} =
             secret.("root", %{"action" => "cancel", "secretId" => item["secretId"]})
  end

  test "OS32 the arguments of another action are refused and the needed ones asked for", %{
    secret: secret,
    network: network
  } do
    for args <- [
          %{"action" => "list", "subject" => "x"},
          %{"action" => "request", "secretId" => "x", "subject" => "x", "email" => "a@b.co"},
          %{"action" => "request"},
          %{"action" => "cancel"},
          %{"action" => "request", "subject" => "x", "email" => "a@b.co", "hours" => 500},
          %{"action" => "request", "subject" => "x", "email" => "a@b.co", "text" => "s3cret"},
          %{}
        ] do
      assert %{error?: true} = secret.("ana", args), inspect(args)
    end

    assert %{rows: [[0]]} =
             Repo.query!("SELECT count(*) FROM knowledge.secret_requests WHERE network_id = $1", [
               network
             ])
  end

  test "OS32 the e-mail of who pastes is required when the server sends mail", %{secret: secret} do
    assert %{error?: true, body: body} =
             secret.("ana", %{"action" => "request", "subject" => "x"})

    assert JSON.encode!(body) =~ "email"
  end

  test "OS32 without mail a request needs no e-mail, and lists without one", %{secret: secret} do
    Application.put_env(:tejente_web, TejenteWeb.Mail,
      adapter: TejenteWeb.Mail.None,
      public_url: "http://localhost"
    )

    assert %{error?: false, body: %{"pasteUrl" => _}} =
             secret.("ana", %{"action" => "request", "subject" => "x"})

    assert %{body: %{"secrets" => [%{"recipientEmail" => nil}], "total" => 1}} =
             secret.("ana", %{"action" => "list"})
  end

  test "OS33 a key asks and cancels with secret.write and lists with secret.read", %{
    secret: secret
  } do
    assert %{error?: false, body: asked} = request(secret, %{}, "writer")
    assert %{error?: true, body: body} = secret.("writer", %{"action" => "list"})
    assert JSON.encode!(body) =~ @read

    assert %{error?: false} = secret.("reader", %{"action" => "list"})

    for args <- [
          %{"action" => "request", "subject" => "x", "email" => "a@b.co"},
          %{"action" => "cancel", "secretId" => asked["secretId"]}
        ] do
      assert %{error?: true, body: body} = secret.("reader", args)
      assert JSON.encode!(body) =~ @write
    end

    assert %{error?: true} = secret.("blind", %{"action" => "list"})
  end

  test "OS33 a key without either does not see the tool", ctx do
    names = fn who ->
      %{message: %{"result" => %{"tools" => tools}}} =
        rpc(ctx.port, ctx.tokens[who], ctx.network, "tools/list")

      Enum.map(tools, & &1["name"])
    end

    assert "secret" in names.("ana")
    assert "secret" in names.("reader")
    assert "secret" in names.("writer")
    refute "secret" in names.("blind")
  end

  test "OS33 neither the read nor the write preset or scope carries them: they are picked one by one" do
    for permissions <- [
          ApiKeyProfiles.permissions("read", false),
          ApiKeyProfiles.permissions("write", true),
          ApiKeyProfiles.for_scopes(~w(read write decide admin))
        ],
        permission <- [@read, @write] do
      refute permission in permissions
    end

    for permission <- [@read, @write] do
      assert permission in ApiKeyProfiles.all()
      assert ApiKeyProfiles.permission_label(permission) != permission

      assert permission in Application.fetch_env!(
               :tejente_accounts,
               Tejente.Accounts.Authorization
             )[:implicit_permissions]
    end
  end

  test "OS32 the description and help say secrets are never sent or read through it", %{
    port: port,
    tokens: tokens,
    network: network
  } do
    for text <- [
          TejenteWeb.Mcp.Definitions.Secret.description(),
          JSON.encode!(call(port, tokens["ana"], network, "help", %{"tool" => "secret"}).body)
        ] do
      assert text =~ "never sent or read through"
    end
  end
end
