defmodule TejenteWeb.RequestLogTest do
  # R12: the request log never holds the token of a link that carries it in its path.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog
  import Phoenix.ConnTest
  import Plug.Conn
  import TejenteWeb.Test.McpHelpers

  alias Tejente.Networks.Memberships.Application.CreateInvitation
  alias TejenteWeb.{Endpoint, RequestLog, SignedLinks}
  alias TejenteWeb.Test.AuthHelpers

  @endpoint TejenteWeb.Endpoint

  @writer ~w(
    knowledge.document.read knowledge.document.write knowledge.claim.read knowledge.area.read
  )
  @hidden "[FILTERED]"

  setup_all do
    real_connections()
    use_disk_vault()
    start_server()
  end

  setup %{port: port} do
    network = create_network(unique("log"), areas())
    token = member(network, "root", :person, ["role:partner"], @writer)

    tool = fn name, args -> call(port, token, network, name, args) end

    rpc = fn name, args ->
      rpc(port, token, network, "tools/call", %{"name" => name, "arguments" => args}, %{
        "mcp-name" => name
      })
    end

    # config/test.exs keeps only warnings: the lines are checked at the level of production
    previous = Logger.level()
    Logger.configure(level: :info)
    on_exit(fn -> Logger.configure(level: previous) end)

    {:ok, network: network, tool: tool, rpc: rpc}
  end

  # one request on a connection of its own, with the path sent as it is written
  defp http(ctx, method, url, body \\ "", headers \\ []) do
    {:ok, conn} = Mint.HTTP.connect(:http, "127.0.0.1", ctx.port)
    {:ok, conn, ref} = Mint.HTTP.request(conn, method, path(url), headers, body)
    collect(conn, ref, {nil, ""})
  end

  defp collect(conn, ref, acc) do
    receive do
      message ->
        {:ok, conn, responses} = Mint.HTTP.stream(conn, message)

        acc =
          Enum.reduce(responses, acc, fn
            {:status, ^ref, status}, {_, body} -> {status, body}
            {:data, ^ref, data}, {status, body} -> {status, body <> data}
            _, acc -> acc
          end)

        if Enum.any?(responses, &match?({:done, ^ref}, &1)) do
          Mint.HTTP.close(conn)
          acc
        else
          collect(conn, ref, acc)
        end
    after
      30_000 -> flunk("no response")
    end
  end

  defp path("http" <> _ = url), do: URI.parse(url).path
  defp path(path), do: path

  defp logged(fun), do: with_log([level: :info], fun)

  defp arrivals(log),
    do: Regex.scan(~r/\[info\] ((?:GET|HEAD|POST|PUT|PATCH|DELETE|OPTIONS) .*)$/m, log)

  defp answers(log), do: Regex.scan(~r/\[info\] ((?:Sent|Chunked) \d+) in \d+(?:ms|µs)$/m, log)

  # exactly one line on arrival and one with the status and the duration, and no token anywhere
  defp assert_lines(log, request, answer, token) do
    assert [[_, ^request]] = arrivals(log), log
    assert [[_, ^answer]] = answers(log), log
    if token, do: refute(log =~ token, "the token is in the log")
  end

  defp token_of(url), do: url |> path() |> String.split("/") |> Enum.at(4)

  defp sha(bytes), do: "sha256:" <> Base.encode16(:crypto.hash(:sha256, bytes), case: :lower)

  defp announce(ctx, bytes) do
    args = %{
      "action" => "deposit",
      "requestId" => unique("req"),
      "area" => "projects",
      "name" => "plan.bin",
      "size" => byte_size(bytes),
      "sha256" => sha(bytes)
    }

    assert %{error?: false, body: link} = ctx.tool.("custody", args)
    link
  end

  defp installation(values) do
    previous = Application.get_env(:tejente_knowledge, :overrides)
    Application.put_env(:tejente_knowledge, :overrides, values)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:tejente_knowledge, :overrides, previous),
        else: Application.delete_env(:tejente_knowledge, :overrides)
    end)
  end

  defp invitation(network) do
    admin = AuthHelpers.create_user()
    add_member(network, admin, "ana", [], true)
    guest = AuthHelpers.create_user()

    {:ok, %{token: token}} =
      CreateInvitation.run(%{
        actor: Tejente.Shared.Actor.user(admin.id, []),
        network: network,
        email: unique("guest") <> "@example.com",
        actor_id: "nuria",
        kind: :person,
        roles: [],
        admin: false
      })

    {token, guest}
  end

  test "R12 opening and accepting an invitation leaves its lines without the token", ctx do
    {token, guest} = invitation(ctx.network)

    {conn, log} = logged(fn -> get(build_conn(), "/invitations/#{token}") end)
    assert conn.status == 200
    assert_lines(log, "GET /invitations/#{@hidden}", "Sent 200", token)
    assert conn.request_path == "/invitations/#{token}"

    conn =
      post(recycle(conn), "/log-in", %{user: %{email: guest.email, password: guest.password}})

    conn = get(recycle(conn), "/invitations/#{token}")

    {conn, log} = logged(fn -> post(recycle(conn), "/invitations/#{token}/accept") end)
    assert redirected_to(conn) == "/n/#{ctx.network}"
    assert_lines(log, "POST /invitations/#{@hidden}/accept", "Sent 302", token)
  end

  test "R12 an upload and a download leave their lines without the token", ctx do
    bytes = :crypto.strong_rand_bytes(2_000)
    url = announce(ctx, bytes)["uploadUrl"]
    token = token_of(url)
    kind = "/n/#{ctx.network}/uploads/#{@hidden}"

    {{status, body}, log} = logged(fn -> http(ctx, "PUT", url, bytes) end)
    assert status == 201
    assert_lines(log, "PUT " <> kind, "Sent 201", token)

    assert %{body: %{"downloadUrl" => download}} =
             ctx.tool.("custody", %{
               "action" => "get",
               "documentId" => JSON.decode!(body)["documentId"]
             })

    {{status, got}, log} = logged(fn -> http(ctx, "GET", download) end)
    assert {status, got} == {200, bytes}

    assert_lines(
      log,
      "GET /n/#{ctx.network}/downloads/#{@hidden}",
      "Chunked 200",
      token_of(download)
    )
  end

  test "R12 an upload in parts leaves the lines of a part and of complete without the token",
       ctx do
    installation(
      custody_default_bytes: 5_000_000,
      custody_max_bytes: 5_000_000,
      custody_chunk_bytes: 1_000
    )

    bytes = :crypto.strong_rand_bytes(1_500)
    link = announce(ctx, bytes)
    token = token_of(link["completeUrl"])
    kind = "/n/#{ctx.network}/uploads/#{@hidden}"

    for {part, number} <- [{binary_part(bytes, 0, 1_000), 1}, {binary_part(bytes, 1_000, 500), 2}] do
      url = String.replace(link["partUrl"], "{part}", Integer.to_string(number))
      {{status, _}, log} = logged(fn -> http(ctx, "PUT", url, part) end)
      assert status == 200
      assert_lines(log, "PUT #{kind}/parts/#{number}", "Sent 200", token)
    end

    {{status, _}, log} = logged(fn -> http(ctx, "POST", link["completeUrl"]) end)
    assert status == 201
    assert_lines(log, "POST #{kind}/complete", "Sent 201", token)
  end

  test "R12 a diagram leaves its lines without the token", ctx do
    %{message: %{"result" => %{"content" => [%{"text" => text} | _]}}} =
      ctx.rpc.("list_areas", %{"action" => "diagram"})

    url = JSON.decode!(text)["url"]

    {{status, _}, log} = logged(fn -> http(ctx, "GET", url) end)
    assert status == 200

    assert_lines(
      log,
      "GET /n/#{ctx.network}/diagrams/#{@hidden}",
      "Sent 200",
      token_of(url)
    )
  end

  test "R12 the token is hidden whatever the answer, the method and the rest of the path", ctx do
    bytes = "0123456789"
    url = announce(ctx, bytes)["uploadUrl"]
    token = token_of(url)
    claims = %{user_id: "u", nonce: "n", size: 1, document_id: "d"}

    expired =
      Phoenix.Token.sign(
        Endpoint,
        "custody download",
        Map.put(claims, :network, ctx.network),
        signed_at: System.system_time(:second) - 100_000
      )

    n = "/n/#{ctx.network}"
    h = @hidden
    upload = "#{n}/uploads/#{token}"

    for {method, sent, line, status, secret, body} <- [
          {"GET", "#{n}/downloads/#{expired}", "#{n}/downloads/#{h}", 403, expired, ""},
          {"GET", "#{n}/diagrams/#{token}x", "#{n}/diagrams/#{h}", 403, token, ""},
          {"PUT", "#{upload}/parts/x", "#{n}/uploads/#{h}/parts/x", 403, token, "1"},
          {"DELETE", upload, "#{n}/uploads/#{h}", 404, token, ""},
          {"GET", upload <> "/", "#{n}/uploads/#{h}", 404, token, ""},
          {"GET", upload <> "/more/#{token}x", "#{n}/uploads/#{h}/more/", 404, nil, ""},
          {"GET", "//invitations//invented-token", "/invitations/#{h}", 404, "invented-token",
           ""},
          {"GET", "/invitations/invented-token/", "/invitations/#{h}", 404, "invented-token", ""},
          {"DELETE", "/invitations/invented-token", "/invitations/#{h}", 404, "invented-token",
           ""},
          {"GET", "/invitations/invented-token/no/such", "/invitations/#{h}/no/such", 404,
           "invented-token", ""},
          # more bytes than announced
          {"PUT", upload, "#{n}/uploads/#{h}", 400, token, bytes <> bytes}
        ] do
      {{got, answer}, log} = logged(fn -> http(ctx, method, sent, body) end)
      assert got == status, "#{method} #{sent}: #{got} #{answer}"

      # the last segment of that case repeats the token on purpose: only the first one is one
      line = if String.ends_with?(line, "/more/"), do: line <> token <> "x", else: line
      assert_lines(log, "#{method} #{line}", "Sent #{status}", secret)
    end
  end

  test "R12 a body the parsers refuse leaves both lines without the token", ctx do
    headers = [{"content-type", "application/json"}]

    {{status, _}, log} =
      logged(fn -> http(ctx, "POST", "/invitations/invented-token/accept", "{", headers) end)

    assert status == 400
    assert_lines(log, "POST /invitations/#{@hidden}/accept", "Sent 400", "invented-token")
  end

  test "R12 other requests leave the same lines as before", ctx do
    {conn, log} = logged(fn -> get(build_conn(), "/log-in") end)
    assert conn.status == 200
    assert_lines(log, "GET /log-in", "Sent 200", nil)

    path = "/n/#{ctx.network}/documents/doc-1"
    {conn, log} = logged(fn -> get(build_conn(), path) end)
    assert_lines(log, "GET #{path}", "Sent #{conn.status}", nil)
  end

  test "R12 every route and every signed link with a token comes out hidden" do
    # a parameter not listed in one of the two has to be judged: a secret under another name is added here
    secret = ["token"]
    public = ~w(network id area actor slug number)

    for %{path: path} <- TejenteWeb.Router.__routes__() do
      segments = String.split(path, "/", trim: true)
      params = for <<marker, name::binary>> <- segments, marker in ~c":*", do: name
      assert params -- (secret ++ public) == [], "unjudged parameter in #{path}"

      if Enum.any?(params, &(&1 in secret)) do
        concrete =
          Enum.map(segments, fn
            ":token" -> "invented-token"
            ":" <> _ -> "x"
            segment -> segment
          end)

        assert {:ok, hidden} = RequestLog.hidden_path(concrete), path
        refute hidden =~ "invented-token", path
      end
    end

    kinds = signed_kinds()
    assert :upload in kinds and :diagram in kinds

    for kind <- kinds do
      url = SignedLinks.url(kind, "net", %{user_id: "u"})
      segments = String.split(URI.parse(url).path, "/", trim: true)
      assert {:ok, hidden} = RequestLog.hidden_path(segments), Atom.to_string(kind)
      refute hidden =~ List.last(segments)
    end
  end

  # the kinds `SignedLinks.url/3` takes, read from its spec so that a new one is checked too
  defp signed_kinds do
    {:ok, specs} = Code.Typespec.fetch_specs(SignedLinks)

    {_, [{:type, _, :fun, [{:type, _, :product, [kind | _]}, _]}]} =
      List.keyfind!(specs, {:url, 3}, 0)

    {:type, _, :union, atoms} = kind
    for {:atom, _, atom} <- atoms, do: atom
  end

  test "R12 the path is hidden or left alone, never refused" do
    assert RequestLog.hidden_path(["invitations", <<0xFF, "%ZZ">>]) ==
             {:ok, "/invitations/[FILTERED]"}

    for segments <- [
          [],
          ["invitations"],
          ["n"],
          ["n", "net", "uploads"],
          ["n", "net", "documents", "doc-1"],
          ["log-in"],
          ["*"]
        ] do
      assert RequestLog.hidden_path(segments) == :none
    end
  end

  test "R12 the redirect to https of production writes no line" do
    config = Config.Reader.read!(Path.expand("../../../../config/prod.exs", __DIR__), env: :prod)
    opts = Plug.SSL.init(config[:tejente_web][Endpoint][:force_ssl])

    {conn, log} =
      logged(fn ->
        Plug.SSL.call(Plug.Test.conn(:get, "http://example.org/invitations/invented-token"), opts)
      end)

    assert conn.status == 301
    assert [location] = get_resp_header(conn, "location")
    assert location == "https://example.org/invitations/invented-token"
    refute log =~ "invented-token"
    refute log =~ "Plug.SSL"
  end
end
