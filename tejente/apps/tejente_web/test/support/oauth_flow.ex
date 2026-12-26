defmodule TejenteWeb.Test.MailCapture do
  @moduledoc """
  A mail adapter that hands every message to the process that sends it (the test), or to `config[:notify]`
  when the mail leaves the request (`Mail.deliver_later/1` runs in a task).
  """
  @behaviour TejenteWeb.Mail

  @impl true
  def deliver(message, config) do
    if delay = config[:delay], do: Process.sleep(delay)
    send(config[:notify] || self(), {:mail, message})
    :ok
  end
end

defmodule TejenteWeb.Test.OAuthFlow do
  @moduledoc """
  The OAuth door as an agent and a person walk it, over HTTP (request 12): register, send the person to the
  page, e-mail, PIN, consent, code, token. Used by the tests of the server, of the bearer and of the
  acceptance. Nothing here knows the internals: only the addresses and the pages.
  """
  import ExUnit.Assertions
  import Phoenix.ConnTest

  @endpoint TejenteWeb.Endpoint
  @redirect "http://localhost:9999/callback"

  def redirect_uri, do: @redirect

  @doc "Turns the pilot on for the given networks and sends mail to the test process; undone at exit."
  def pilot(networks) do
    previous = Application.get_env(:tejente_web, TejenteWeb.OAuth)
    mail = Application.get_env(:tejente_web, TejenteWeb.Mail)

    Application.put_env(:tejente_web, TejenteWeb.OAuth, enabled_networks: networks)

    Application.put_env(:tejente_web, TejenteWeb.Mail,
      adapter: TejenteWeb.Test.MailCapture,
      # the PIN leaves the request (ML9)
      notify: self(),
      public_url: "http://localhost"
    )

    ExUnit.Callbacks.on_exit(fn ->
      restore(TejenteWeb.OAuth, previous)
      restore(TejenteWeb.Mail, mail)
    end)
  end

  defp restore(key, nil), do: Application.delete_env(:tejente_web, key)
  defp restore(key, value), do: Application.put_env(:tejente_web, key, value)

  def issuer, do: TejenteWeb.OAuth.Pilot.issuer()
  def resource(network), do: TejenteWeb.OAuth.Pilot.resource(network)

  @doc "Registers a client the way an MCP client does. Returns its `client_id`."
  def register(name \\ "Muse", redirect \\ @redirect) do
    conn =
      build_conn()
      |> Plug.Conn.put_req_header("content-type", "application/json")
      |> post("/oauth/register", Jason.encode!(%{client_name: name, redirect_uris: [redirect]}))

    assert %{"client_id" => id} = json_response(conn, 201)
    id
  end

  def verifier, do: Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)
  def challenge(v), do: :crypto.hash(:sha256, v) |> Base.url_encode64(padding: false)

  def authorize_params(client_id, network, verifier, overrides \\ %{}) do
    Map.merge(
      %{
        "client_id" => client_id,
        "redirect_uri" => @redirect,
        "response_type" => "code",
        "code_challenge" => challenge(verifier),
        "code_challenge_method" => "S256",
        "scope" => "read",
        "resource" => resource(network),
        "state" => "state-xyz"
      },
      overrides
    )
  end

  @doc "Opens the page: returns the conn (with its session) for the next step."
  def open(params), do: get(build_conn(), "/oauth/authorize?" <> URI.encode_query(params))

  def fields(conn) do
    html = conn.resp_body

    for [_, name, value] <-
          Regex.scan(~r/<input type="hidden" name="([^"]+)" value="([^"]*)">/, html),
        into: %{},
        do: {name, unescape(value)}
  end

  defp unescape(value),
    do:
      value
      |> String.replace("&amp;", "&")
      |> String.replace("&quot;", "\"")
      |> String.replace("&#39;", "'")
      |> String.replace("&lt;", "<")
      |> String.replace("&gt;", ">")

  def submit(conn, path, extra) do
    conn |> recycle() |> post(path, Map.merge(fields(conn), extra))
  end

  @doc "The PIN in the mail the test process received, or nil. Other mails are passed over."
  def received_pin do
    receive do
      {:mail, %{text: text}} ->
        case Regex.run(~r/Tu PIN: (\d{6})/, text) do
          [_, pin] -> pin
          _ -> received_pin()
        end
    after
      2_000 -> nil
    end
  end

  @doc "Walks the three pages as `email`; returns the conn after the last step (a redirect on success)."
  def walk(params, email, opts \\ []) do
    conn = open(params)
    assert html_response(conn, 200) =~ "Tu correo"
    conn = submit(conn, "/oauth/authorize/email", %{"email" => email})
    assert html_response(conn, 200) =~ "PIN"
    pin = opts[:pin] || received_pin() || flunk("no PIN mail")
    conn = submit(conn, "/oauth/authorize/pin", %{"pin" => pin})
    assert html_response(conn, 200) =~ "Permitir"
    scopes = Keyword.get(opts, :scopes, String.split(params["scope"], " "))
    decision = opts[:decision] || "approve"
    submit(conn, "/oauth/authorize/consent", %{"decision" => decision, "scopes" => scopes})
  end

  @doc "The query of the redirect the page answered with."
  def redirected(conn) do
    location =
      conn |> Plug.Conn.get_resp_header("location") |> List.first() || flunk("no redirect")

    URI.parse(location).query |> URI.decode_query()
  end

  def token(code, client_id, verifier) do
    build_conn()
    |> post("/oauth/token", %{
      "grant_type" => "authorization_code",
      "client_id" => client_id,
      "code" => code,
      "redirect_uri" => @redirect,
      "code_verifier" => verifier
    })
  end

  def refresh(refresh_token, client_id) do
    build_conn()
    |> post("/oauth/token", %{
      "grant_type" => "refresh_token",
      "client_id" => client_id,
      "refresh_token" => refresh_token
    })
  end

  @doc "An agent hands back one of its tokens (RFC 7009)."
  def revoke(token, client_id, extra \\ %{}) do
    params = Map.merge(%{"client_id" => client_id, "token" => token}, extra)
    post(build_conn(), "/oauth/revoke", params)
  end

  @doc "The whole walk: an agent that gets an access token for `email` in `network`. Returns the token response."
  def connect(email, network, scope \\ "read", opts \\ []) do
    client = opts[:client] || register()
    v = verifier()
    conn = walk(authorize_params(client, network, v, %{"scope" => scope}), email, opts)
    %{"code" => code} = redirected(conn)
    response = json_response(token(code, client, v), 200)
    Map.put(response, "client_id", client)
  end
end
