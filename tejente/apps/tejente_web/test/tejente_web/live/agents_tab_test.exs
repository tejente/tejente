defmodule TejenteWeb.AgentsTabTest do
  # AG1..AG5: the Agentes tab of the admin hub, for the admin of the network.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Accounts.ApiKeys.Application.{CreateApiKey, FindActorByApiKey}
  alias Tejente.Accounts.OAuth.{CheckConnection, RecordConnection}
  alias Tejente.Networks.Memberships.Application.UpdateMember
  alias Tejente.Shared.Actor
  alias TejenteWeb.Test.McpHelpers

  setup %{conn: conn} do
    McpHelpers.create_network("estudio", [
      %{"id" => "projects", "owner" => "role:partner", "policy" => %{"level" => "open"}}
    ])

    McpHelpers.create_network("otra", [])

    {admin_conn, admin} = log_in(conn)
    McpHelpers.add_member("estudio", admin, "ana", ["role:partner"], true)
    {luis_conn, luis} = log_in(build_conn())
    McpHelpers.add_member("estudio", luis, "luis", [])
    {_, boss} = log_in(build_conn())
    McpHelpers.add_member("otra", boss, "jefa", [], true)
    %{conn: admin_conn, luis_conn: luis_conn, admin: admin, luis: luis, boss: boss}
  end

  defp key(user, network, name, opts \\ []) do
    {:ok, created} =
      CreateApiKey.run(%{
        id: Ecto.UUID.generate(),
        name: name,
        permissions: Keyword.get(opts, :permissions, ["knowledge.claim.read"]),
        network: network,
        full: Keyword.get(opts, :full, false),
        actor: user.actor
      })

    created
  end

  defp connection(user, network, name, scopes \\ ["read", "net:estudio"]) do
    {:ok, %{id: id}} =
      RecordConnection.run(%{
        user_id: user.id,
        network: network,
        client_id: Ecto.UUID.generate(),
        client_name: name,
        scopes: scopes
      })

    id
  end

  defp revoke(view, params),
    do: view |> with_target("#agents") |> render_click("revoke", params)

  test "AG1 the admin sees the keys and connections of the network with owner and profile",
       %{conn: conn, luis: luis} do
    mine = key(luis, "estudio", "Claude de Luis", full: true, permissions: [])
    connection(luis, "estudio", "Muse remoto", ["read", "net:estudio"])

    {:ok, view, html} = live(conn, "/n/estudio/admin?tab=agents")

    assert has_element?(view, ~s(#tab-agents[aria-current="page"]))
    assert has_element?(view, ~s(#agent-key-#{mine.id}), "Claude de Luis")
    assert has_element?(view, ~s(#agent-key-#{mine.id}), "luis")
    assert has_element?(view, ~s(#agent-key-#{mine.id}), "Clave")
    assert has_element?(view, ~s(#agent-key-#{mine.id} [data-profile="full"]))
    assert has_element?(view, ~s([id^="agent-connection-"]), "Muse remoto")
    assert has_element?(view, ~s([id^="agent-connection-"] [data-profile="read"]))
    assert has_element?(view, ~s([id^="agent-connection-"]), "Conexión")
    assert html =~ "Nunca"
  end

  test "AG1 a custom profile is shown as custom", %{conn: conn, luis: luis} do
    custom = key(luis, "estudio", "Solo proponer", permissions: ["knowledge.claim.propose"])
    {:ok, view, _} = live(conn, "/n/estudio/admin?tab=agents")
    assert has_element?(view, ~s(#agent-key-#{custom.id} [data-profile="custom"]))
  end

  test "AG1 the agents of another network never appear", %{conn: conn, boss: boss} do
    theirs = key(boss, "otra", "Clave ajena")
    connection(boss, "otra", "Conexión ajena", ["read", "net:otra"])

    {:ok, view, html} = live(conn, "/n/estudio/admin?tab=agents")
    refute has_element?(view, ~s(#agent-key-#{theirs.id}))
    refute html =~ "Clave ajena"
    refute html =~ "Conexión ajena"
    assert has_element?(view, "#agents-empty")
  end

  test "AG1 an owner who left the network is marked, not hidden", %{conn: conn} do
    {_, stranger} = log_in(build_conn())
    gone = key(stranger, "estudio", "Clave huérfana")
    {:ok, view, _} = live(conn, "/n/estudio/admin?tab=agents")
    assert has_element?(view, ~s(#agent-key-#{gone.id}), "Ya no es miembro")
  end

  test "AG2 revoking a key stops that agent and the row goes", %{conn: conn, luis: luis} do
    created = key(luis, "estudio", "Claude de Luis")
    other = key(luis, "estudio", "Otra clave")
    assert {:ok, _} = FindActorByApiKey.run(%{token: created.token})

    {:ok, view, _} = live(conn, "/n/estudio/admin?tab=agents")
    assert has_element?(view, ~s(#revoke-key-#{created.id}[data-confirm]))
    view |> element("#revoke-key-#{created.id}") |> render_click()

    refute has_element?(view, ~s(#agent-key-#{created.id}))
    assert has_element?(view, ~s(#agent-key-#{other.id}))
    assert {:error, :invalid_api_key} = FindActorByApiKey.run(%{token: created.token})
    assert {:ok, _} = FindActorByApiKey.run(%{token: other.token})
  end

  test "AG3 revoking a connection stops that agent", %{conn: conn, luis: luis} do
    id = connection(luis, "estudio", "Muse remoto")
    keep = connection(luis, "estudio", "Codex")
    check = &CheckConnection.run(%{connection_id: &1, user_id: luis.id, network: "estudio"})
    assert {:ok, _} = check.(id)

    {:ok, view, _} = live(conn, "/n/estudio/admin?tab=agents")
    assert has_element?(view, ~s(#revoke-connection-#{id}[data-confirm]))
    view |> element("#revoke-connection-#{id}") |> render_click()

    refute has_element?(view, ~s(#agent-connection-#{id}))
    assert has_element?(view, ~s(#agent-connection-#{keep}))
    assert {:error, :invalid_token} = check.(id)
    assert {:ok, _} = check.(keep)
  end

  test "AG2 a key of another network cannot be revoked from this tab", %{conn: conn, boss: boss} do
    theirs = key(boss, "otra", "Clave ajena")
    {:ok, view, _} = live(conn, "/n/estudio/admin?tab=agents")

    html = revoke(view, %{"kind" => "key", "id" => theirs.id})
    assert html =~ "No se encontró"
    assert {:ok, _} = FindActorByApiKey.run(%{token: theirs.token})
  end

  test "AG4 neither the secret nor its hash is shown", %{conn: conn, luis: luis} do
    created = key(luis, "estudio", "Claude de Luis")
    secret = created.token |> String.split("_", parts: 3) |> List.last()
    hash = :crypto.hash(:sha256, secret)

    {:ok, _view, html} = live(conn, "/n/estudio/admin?tab=agents")
    assert html =~ "Claude de Luis"
    refute html =~ secret
    refute html =~ created.token
    refute html =~ Base.encode16(hash, case: :lower)
    refute html =~ Base.encode16(hash, case: :upper)
    refute html =~ Base.url_encode64(hash, padding: false)
    refute html =~ Base.encode64(hash)
    refute html =~ "secret_hash"
  end

  test "AG5 a member without admin does not enter the tab", %{luis_conn: luis} do
    assert {:error, {:redirect, %{to: "/n/estudio", flash: %{"error" => _}}}} =
             live(luis, "/n/estudio/admin?tab=agents")
  end

  test "AG5 an admin demoted while the page is open cannot revoke", %{
    conn: conn,
    luis: luis,
    admin: admin
  } do
    created = key(luis, "estudio", "Claude de Luis")
    id = connection(luis, "estudio", "Muse remoto")
    {:ok, view, _} = live(conn, "/n/estudio/admin?tab=agents")

    # a second admin demotes ana
    {_, second} = log_in(build_conn())
    McpHelpers.add_member("estudio", second, "bea", [], true)

    assert {:ok, _} =
             UpdateMember.run(%{
               actor: Actor.user(second.id, []),
               network: "estudio",
               actor_id: "ana",
               admin: false
             })

    _ = admin
    html = revoke(view, %{"kind" => "key", "id" => created.id})
    assert html =~ "No tienes permiso"
    assert {:ok, _} = FindActorByApiKey.run(%{token: created.token})

    html = revoke(view, %{"kind" => "connection", "id" => id})
    assert html =~ "No tienes permiso"

    assert {:ok, _} =
             CheckConnection.run(%{connection_id: id, user_id: luis.id, network: "estudio"})
  end

  test "AG1 an unknown kind is refused without crashing", %{conn: conn} do
    {:ok, view, _} = live(conn, "/n/estudio/admin?tab=agents")
    assert revoke(view, %{"kind" => "nope", "id" => "x"}) =~ "No se encontró"
  end
end
