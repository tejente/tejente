defmodule TejenteWeb.Onboarding.FirstCriterionTest do
  # ON41: in a network born with its area, the first criterion is saved with nobody creating one.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Networks.Networks.Application.CreateNetwork
  alias Tejente.Shared.Actor
  alias TejenteWeb.Test.{AuthHelpers, McpHelpers, OAuthFlow}

  @text "Quotes are valid for thirty days."

  setup %{conn: conn} do
    {:ok, _} =
      CreateNetwork.run(%{
        actor: Actor.system(),
        id: "estudio",
        name: "Estudio",
        first_area: "General criteria."
      })

    {conn, ana} = log_in(conn)
    McpHelpers.add_member("estudio", ana, "ana", ["role:admin"], true)
    Map.merge(McpHelpers.start_server(), %{conn: conn, ana: ana})
  end

  defp ok(port, token, tool, args) do
    assert %{error?: false, body: body} = McpHelpers.call(port, token, "estudio", tool, args)
    body
  end

  defp propose(port, token, text) do
    ok(port, token, "propose", %{
      "requestId" => McpHelpers.unique("req"),
      "type" => "new",
      "area" => "general",
      "text" => text,
      "source" => %{"location" => "drive://criteria", "excerpt" => text}
    })["claimId"]
  end

  defp approval(id),
    do: %{"requestId" => McpHelpers.unique("dec"), "ids" => [id], "action" => "approve"}

  defp published?(port, token, id) do
    %{body: body} = McpHelpers.call(port, token, "estudio", "get_claim", %{"id" => id})
    body["state"] == "active"
  end

  defp approve(port, token, id) do
    refute published?(port, token, id)
    assert %{"results" => [%{"ok" => true}]} = ok(port, token, "decide", approval(id))
    assert published?(port, token, id)
  end

  defp welcome_key(conn) do
    {:ok, view, _} = live(conn, "/n/estudio/welcome")

    html =
      view |> element("#welcome-agent-form") |> render_submit(%{"name" => "Agente de Ana"})

    [token] = Regex.run(~r/ak_[a-z2-7]{8}_[\w-]+/, html)
    token
  end

  test "ON41 the key of the welcome proposes and approves in general", %{conn: conn, port: port} do
    token = welcome_key(conn)

    approve(port, token, propose(port, token, @text))
  end

  test "ON41 an OAuth connection of read, write and decide proposes and approves in general",
       %{ana: ana, port: port} do
    OAuthFlow.pilot(["estudio"])
    token = OAuthFlow.connect(ana.email, "estudio", "read write decide")["access_token"]

    approve(port, token, propose(port, token, @text))
  end

  test "ON41 a member invited in step 2 reads it and proposes another, and cannot approve",
       %{conn: conn, port: port} do
    admin = welcome_key(conn)
    id = propose(port, admin, @text)
    approve(port, admin, id)

    marta = AuthHelpers.create_user()
    {:ok, view, _} = live(conn, "/n/estudio/welcome/invite")

    view |> element("#welcome-invite") |> render_submit(%{"emails" => marta.email})

    for pid <- Task.Supervisor.children(TejenteWeb.MailTasks) do
      ref = Process.monitor(pid)
      assert_receive {:DOWN, ^ref, :process, ^pid, _}, 5_000
    end

    [_, invitation] = Regex.run(~r{/invitations/(inv_[A-Za-z0-9_-]+)}, render(view))

    build_conn()
    |> Phoenix.ConnTest.init_test_session(%{"user_token" => marta.token})
    |> post("/invitations/#{invitation}/accept")

    token =
      Plug.Test.conn(:get, "/")
      |> AuthHelpers.with_api_key_of(marta, McpHelpers.member_permissions(), "estudio", nil)
      |> McpHelpers.token()

    assert %{"actor" => %{"roles" => ["role:member"]}} = ok(port, token, "whoami", %{})
    assert inspect(ok(port, token, "get_claim", %{"id" => id})) =~ @text

    theirs = propose(port, token, "Deliveries go out on Fridays.")

    assert %{error?: false, body: %{"results" => [%{"ok" => false}]}} =
             McpHelpers.call(port, token, "estudio", "decide", approval(theirs))
  end
end
