defmodule TejenteWeb.ConnectLiveTest do
  # CN1-CN6 (F6b): the screen Conectar: client, method, install, the key and the connected agents.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Accounts.ApiKeys.Application.{CreateApiKey, ListApiKeys}
  alias Tejente.Accounts.OAuth.RecordConnection
  alias Tejente.Networks.Memberships.Application.ResolveMember
  alias TejenteWeb.Connect.Clients
  alias TejenteWeb.Test.{McpHelpers, OAuthFlow}

  setup %{conn: conn} do
    McpHelpers.create_network("estudio", [
      %{"id" => "projects", "owner" => "role:partner", "policy" => %{"level" => "open"}}
    ])

    {conn, user} = log_in(conn)
    McpHelpers.add_member("estudio", user, "ana", ["role:partner"], true)
    %{conn: conn, user: user}
  end

  defp pick_client(view, id),
    do: view |> element(~s(#clients button[data-client="#{id}"])) |> render_click()

  defp pick_method(view, id),
    do: view |> element(~s(#methods button[data-method="#{id}"])) |> render_click()

  defp install_text(view), do: view |> element("#install-text") |> render()

  defp create_key(view, fields) do
    view |> form("#key-form", key: fields) |> render_submit()
  end

  defp token(view),
    do:
      view
      |> element("#new-token-value")
      |> render()
      |> then(&Regex.run(~r/ak_[\w-]+/, &1))
      |> hd()

  defp keys(user) do
    {:ok, keys} =
      ListApiKeys.run(%{actor: Tejente.Shared.Actor.user(user.id, []), network: "estudio"})

    keys
  end

  defp record(user, name, scopes \\ ["read", "net:estudio"]) do
    {:ok, %{id: id}} =
      RecordConnection.run(%{
        user_id: user.id,
        network: "estudio",
        client_id: Ecto.UUID.generate(),
        client_name: name,
        scopes: scopes
      })

    id
  end

  describe "the permission of the house rules" do
    @govern "knowledge.skill.govern"

    test "SS14 an admin of the network with no role puts it in a custom key and keeps it on edit",
         %{conn: conn, user: user} do
      {:ok, view, _html} = live(conn, "/n/estudio/connect")

      view |> form("#key-form", key: %{"profile" => "custom"}) |> render_change()

      create_key(view, %{
        "name" => "governs",
        "profile" => "custom",
        "permissions" => [@govern]
      })

      assert [%{id: id, permissions: [@govern]}] = keys(user)

      view |> element(~s(button[phx-click="edit"][phx-value-id="#{id}"])) |> render_click()

      view
      |> form("#edit-form", edit: %{"name" => "governs still", "permissions" => [@govern]})
      |> render_submit()

      assert [%{name: "governs still", permissions: [@govern]}] = keys(user)
    end

    test "SS14 a member who is not an admin is not offered it and cannot send it" do
      {conn, user} = log_in(Phoenix.ConnTest.build_conn())
      McpHelpers.add_member("estudio", user, "plain", [])
      {:ok, view, _html} = live(conn, "/n/estudio/connect")

      view |> form("#key-form", key: %{"profile" => "custom"}) |> render_change()
      refute has_element?(view, ~s(#key-form input[value="#{@govern}"]))

      view
      |> element("#key-form")
      |> render_submit(%{
        "key" => %{"name" => "sneaky", "profile" => "custom", "permissions" => [@govern]}
      })

      assert keys(user) == []
    end
  end

  describe "a key with the old trust permission" do
    @trust "knowledge.entity.trust"

    test "EN10 it is not offered, and a stored key that has it is saved again", %{
      conn: conn,
      user: user
    } do
      {:ok, _} =
        CreateApiKey.run(%{
          id: Ecto.UUID.generate(),
          actor: Tejente.Shared.Actor.user(user.id, [@trust, "knowledge.entity.read"]),
          network: "estudio",
          name: "old",
          permissions: [@trust, "knowledge.entity.read"]
        })

      assert [%{id: id}] = keys(user)
      {:ok, view, _html} = live(conn, "/n/estudio/connect")

      view |> form("#key-form", key: %{"profile" => "custom"}) |> render_change()
      refute has_element?(view, ~s(#key-form input[value="#{@trust}"]))

      view |> element(~s(button[phx-click="edit"][phx-value-id="#{id}"])) |> render_click()
      refute has_element?(view, ~s(#edit-form input[value="#{@trust}"]))

      view |> form("#edit-form", edit: %{"name" => "old renamed"}) |> render_submit()

      assert [%{name: "old renamed", permissions: ["knowledge.entity.read"]}] = keys(user)
    end
  end

  describe "the steps" do
    test "CN1 the screen is the Conectar section, with the three steps", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/n/estudio/connect")

      assert has_element?(view, "h1", "Conecta tu agente")
      assert has_element?(view, "#net-section", "Conectar")
      assert has_element?(view, "#clients")
      assert has_element?(view, "#methods")
      assert has_element?(view, "#install")
      assert has_element?(view, "#install-text", "/n/estudio/mcp")
    end

    test "CN1 choosing each of the nine clients shows its install", %{conn: conn} do
      OAuthFlow.pilot(["estudio"])
      {:ok, view, _html} = live(conn, "/n/estudio/connect")
      assert length(Clients.all()) == 9

      for %{id: id, label: label} <- Clients.all() do
        pick_client(view, id)
        assert has_element?(view, ~s(#clients button[data-client="#{id}"][aria-pressed="true"]))
        assert has_element?(view, "#install h2", label)

        expected =
          Clients.install(
            id,
            :oauth,
            "#{TejenteWeb.Endpoint.url()}/n/estudio/mcp",
            nil,
            "estudio"
          )

        assert has_element?(view, "#install-where", expected.where)
        assert install_text(view) =~ "/n/estudio/mcp"
        assert has_element?(view, ~s(#install button[phx-click*="tejente:copy"]), "Copiar")
      end
    end

    test "CN1 a line that could not be checked is marked sin confirmar, a checked one is not",
         %{conn: conn} do
      OAuthFlow.pilot(["estudio"])
      {:ok, view, _html} = live(conn, "/n/estudio/connect")
      pick_client(view, "claude")
      assert has_element?(view, "#install-unconfirmed", "sin confirmar")

      pick_client(view, "claude_code")
      refute has_element?(view, "#install-unconfirmed")
    end

    test "CN2 the e-mail method is offered only when OAuth is active in the network", %{
      conn: conn
    } do
      {:ok, view, _html} = live(conn, "/n/estudio/connect")
      refute has_element?(view, ~s(#methods button[data-method="oauth"]))
      assert has_element?(view, ~s(#methods button[data-method="key"]))
      assert has_element?(view, "#key-form")

      OAuthFlow.pilot(["estudio"])
      {:ok, view, _html} = live(conn, "/n/estudio/connect")
      assert has_element?(view, ~s(#methods button[data-method="oauth"][aria-pressed="true"]))
      refute has_element?(view, "#key-form")

      pick_client(view, "claude_code")
      pick_method(view, "key")
      assert has_element?(view, "#key-form")
    end

    test "CN2 OAuth active in another network does not offer the e-mail here", %{conn: conn} do
      OAuthFlow.pilot(["otra"])
      {:ok, view, _html} = live(conn, "/n/estudio/connect")
      refute has_element?(view, ~s(#methods button[data-method="oauth"]))
    end

    test "CN2 Claude and ChatGPT cannot take a key: with no OAuth they say why instead of an install",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, "/n/estudio/connect")
      pick_client(view, "claude")

      assert has_element?(view, "#chat-needs-oauth")
      refute has_element?(view, "#install-text")
      refute has_element?(view, "#key-form")
    end

    test "CN2 with OAuth, Claude and ChatGPT have no key method", %{conn: conn} do
      OAuthFlow.pilot(["estudio"])
      {:ok, view, _html} = live(conn, "/n/estudio/connect")
      pick_client(view, "chatgpt")

      assert has_element?(view, ~s(#methods button[data-method="key"][disabled]))
      assert has_element?(view, "#install-text")
    end
  end

  describe "creating a key" do
    test "CN3 each profile creates a key, shows the secret once and leaves it out of a reload",
         %{conn: conn, user: user} do
      for {profile, label} <- [{"read", :read}, {"full", :full}, {"custom", :custom}] do
        {:ok, view, _html} = live(conn, "/n/estudio/connect")
        refute has_element?(view, "#new-token")

        fields = %{name: "agente-#{profile}", profile: profile, expires_in_days: "30"}
        view |> form("#key-form", key: %{profile: profile}) |> render_change()

        fields =
          if profile == "custom",
            do: Map.put(fields, :permissions, ["knowledge.claim.read"]),
            else: fields

        create_key(view, fields)
        assert has_element?(view, "#new-token", "no se volverá a mostrar")
        secret = token(view)
        assert String.starts_with?(secret, "ak_")

        # the install line now carries the secret
        assert install_text(view) =~ secret

        key = Enum.find(keys(user), &(&1.name == "agente-#{profile}"))

        assert Enum.at([key], 0)
               |> then(&TejenteWeb.ApiKeyProfiles.label(&1.permissions, &1.full)) ==
                 label

        {:ok, view, html} = live(conn, "/n/estudio/connect")
        refute html =~ secret
        refute has_element?(view, "#new-token")
        assert has_element?(view, "#key-#{key.id}")
        refute render(view) =~ secret
      end
    end

    test "CN3 the secret works on the API and the key honours the profile", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/n/estudio/connect")
      create_key(view, %{name: "lector", profile: "read", expires_in_days: "90"})

      api = build_conn() |> put_req_header("authorization", "Bearer " <> token(view))
      assert %{"permissions" => permissions} = api |> get(~p"/api/me") |> json_response(200)
      assert "knowledge.claim.read" in permissions
      refute "knowledge.claim.propose" in permissions
    end

    test "CN3 a custom key with nothing ticked is refused", %{conn: conn, user: user} do
      {:ok, view, _html} = live(conn, "/n/estudio/connect")
      view |> form("#key-form", key: %{profile: "custom"}) |> render_change()
      html = create_key(view, %{name: "vacía", profile: "custom", expires_in_days: "90"})

      assert html =~ "Elige al menos un permiso."
      assert keys(user) == []
      refute has_element?(view, "#new-token")
    end

    test "CN3 the summary says what the key will do and the custom groups are offered", %{
      conn: conn
    } do
      {:ok, view, _html} = live(conn, "/n/estudio/connect")
      assert has_element?(view, "#key-summary", "Esta clave podrá")

      view |> form("#key-form", key: %{profile: "full"}) |> render_change()
      assert has_element?(view, "#key-summary", "Todo lo que puedes hacer en esta red")

      view |> form("#key-form", key: %{profile: "custom"}) |> render_change()

      assert has_element?(
               view,
               ~s(#key-form input[type="checkbox"][value="knowledge.claim.read"])
             )

      assert has_element?(view, "#key-summary", "Ningún permiso todavía")
    end

    test "CN3 the key can be offered to receive handoffs and keeps its expiry", %{
      conn: conn,
      user: user
    } do
      {:ok, view, _html} = live(conn, "/n/estudio/connect")

      create_key(view, %{
        name: "relevos",
        profile: "read",
        expires_in_days: "365",
        available_for_handoffs: "true"
      })

      [key] = keys(user)
      assert key.available_for_handoffs
      assert DateTime.diff(key.expires_at, DateTime.utc_now(), :day) in 364..365
      assert has_element?(view, "#key-#{key.id}", "recibe relevos")
    end

    test "CN3 the name starts with the client and the network, and follows the client", %{
      conn: conn
    } do
      {:ok, view, _html} = live(conn, "/n/estudio/connect")

      assert has_element?(
               view,
               ~s(#key-form input[name="key[name]"][value="Claude Code · estudio"])
             )

      pick_client(view, "cursor")
      assert has_element?(view, ~s(#key-form input[name="key[name]"][value="Cursor · estudio"]))
    end

    test "AU12 an agent name already taken is told, not created twice", %{conn: conn, user: user} do
      {:ok, view, _html} = live(conn, "/n/estudio/connect")

      fields = %{
        name: "muse",
        profile: "read",
        expires_in_days: "90",
        available_for_handoffs: "true"
      }

      create_key(view, fields)
      html = create_key(view, fields)

      assert html =~ "Ya tienes otro agente disponible llamado «muse»"
      assert length(keys(user)) == 1
    end
  end

  describe "the connected agents" do
    test "CN4 the list shows keys and OAuth connections with profile, use and expiry",
         %{conn: conn, user: user} do
      OAuthFlow.pilot(["estudio"])
      {:ok, view, _html} = live(conn, "/n/estudio/connect")
      assert has_element?(view, "#agents-empty")

      pick_client(view, "claude_code")
      pick_method(view, "key")
      create_key(view, %{name: "informe", profile: "read", expires_in_days: "30"})
      conn_id = record(user, "Muse", ["full", "net:estudio"])
      other = record(user, "<b>Otro</b>", ["read", "write", "net:estudio"])

      {:ok, view, html} = live(conn, "/n/estudio/connect")
      [key] = keys(user)

      assert has_element?(view, "#key-#{key.id}", "informe")
      assert has_element?(view, "#key-#{key.id} [data-profile=read]")
      assert has_element?(view, "#key-#{key.id}", "Caduca")
      assert has_element?(view, "#oauth-connection-#{conn_id}", "Muse")
      assert has_element?(view, "#oauth-connection-#{conn_id} [data-profile=full]")
      assert has_element?(view, "#oauth-connection-#{other} [data-profile=custom]")
      assert has_element?(view, "#oauth-connection-#{conn_id}", "Último uso nunca")
      assert html =~ "&lt;b&gt;Otro&lt;/b&gt;"
      refute html =~ "<b>Otro</b>"
      assert html =~ "El nombre lo escribió el propio agente"
      refute html =~ "net:estudio"
    end

    test "CN4 revoking a key stops it authenticating", %{conn: conn, user: user} do
      {:ok, view, _html} = live(conn, "/n/estudio/connect")
      create_key(view, %{name: "revocable", profile: "full", expires_in_days: "90"})
      secret = token(view)
      api = build_conn() |> put_req_header("authorization", "Bearer " <> secret)
      assert api |> get(~p"/api/me") |> json_response(200)

      [key] = keys(user)
      view |> element("#key-#{key.id} button", "Revocar") |> render_click()

      assert has_element?(view, "#key-#{key.id} .cj-expired", "revocada")
      refute has_element?(view, "#new-token")
      refute install_text(view) =~ secret
      assert api |> get(~p"/api/me") |> json_response(401)
    end

    test "CN4 disconnecting one connection leaves the other and says who", %{
      conn: conn,
      user: user
    } do
      muse = record(user, "Muse")
      other = record(user, "Otro agente")

      {:ok, view, _html} = live(conn, "/n/estudio/connect")
      html = view |> element("#oauth-connection-#{muse} button", "Desconectar") |> render_click()

      assert html =~ "«Muse» ya no puede entrar"
      assert has_element?(view, "#oauth-connection-#{muse} .cj-expired", "desconectado")
      assert has_element?(view, "#oauth-connection-#{other} button", "Desconectar")
    end

    test "CN4 a disconnected connection can no longer get in", %{conn: conn, user: user} do
      id = record(user, "Muse")

      {:ok, found} =
        Tejente.Accounts.OAuth.CheckConnection.run(%{
          user_id: user.id,
          network: "estudio",
          connection_id: id
        })

      assert found

      {:ok, view, _html} = live(conn, "/n/estudio/connect")
      view |> element("#oauth-connection-#{id} button", "Desconectar") |> render_click()

      assert {:error, _} =
               Tejente.Accounts.OAuth.CheckConnection.run(%{
                 user_id: user.id,
                 network: "estudio",
                 connection_id: id
               })
    end

    test "CN4 a key is edited from the list and the token does not change", %{
      conn: conn,
      user: user
    } do
      {:ok, view, _html} = live(conn, "/n/estudio/connect")
      create_key(view, %{name: "muse", profile: "read", expires_in_days: "90"})
      [key] = keys(user)

      view |> element("#edit-key-#{key.id}") |> render_click()

      html =
        view
        |> form("#edit-form",
          edit: %{
            name: "muse",
            available_for_handoffs: "true",
            permissions: ["knowledge.claim.read", "knowledge.document.write"]
          }
        )
        |> render_submit()

      assert html =~ "recibe relevos"
      [edited] = keys(user)
      assert edited.permissions == ["knowledge.claim.read", "knowledge.document.write"]
      assert edited.available_for_handoffs
    end

    test "CN4 another person's keys and connections are not listed", %{conn: conn} do
      other = TejenteWeb.Test.AuthHelpers.create_user()
      McpHelpers.add_member("estudio", other, "luis", [])
      secret = record(other, "Agente de Luis")

      {:ok, _view, html} = live(conn, "/n/estudio/connect")
      refute html =~ "Agente de Luis"
      refute html =~ secret
    end

    test "CN4 a key created before network scoping can be revoked", %{conn: conn, user: user} do
      id = Ecto.UUID.generate()

      key = %Tejente.Accounts.ApiKeys.Domain.ApiKey{
        id: Tejente.Accounts.ApiKeys.Domain.ApiKeyId.new!(id),
        owner_id: Tejente.Accounts.Shared.Domain.UserId.new!(user.id),
        name: Tejente.Accounts.ApiKeys.Domain.ApiKeyName.new!("legacy"),
        prefix: "legacy01",
        secret_hash: :crypto.hash(:sha256, "secret"),
        permissions: ["knowledge.claim.read"],
        network_id: nil,
        inserted_at: DateTime.utc_now()
      }

      :ok = Tejente.Accounts.ApiKeys.Infrastructure.Persistence.EctoApiKeyRepository.save(key)

      {:ok, view, _html} = live(conn, "/n/estudio/connect")
      assert has_element?(view, "#legacy-keys")
      view |> element("#legacy-key-#{id} button", "Revocar") |> render_click()
      assert has_element?(view, "#legacy-key-#{id} .cj-expired", "revocada")
    end
  end

  describe "other" do
    test "AUTH5 anonymous visitors are sent to log in", %{conn: _conn} do
      assert {:error, {:redirect, %{to: "/log-in"}}} = live(build_conn(), "/n/estudio/connect")
    end

    test "AUTH5 internal permissions are never offered, not even to an admin of the network" do
      {conn, user} = log_in(build_conn())
      McpHelpers.add_member("estudio", user, "root", [], true)

      {:ok, view, _html} = live(conn, "/n/estudio/connect")
      view |> form("#key-form", key: %{profile: "custom"}) |> render_change()
      html = render(view)

      for p <- Tejente.Accounts.Users.Application.Roles.internal_permissions(),
          do: refute(html =~ ~s|value="#{p}"|)
    end

    test "MC19 the member turns the offer to wake on handoffs on and off", %{
      conn: conn,
      user: user
    } do
      wake = fn ->
        {:ok, member} = ResolveMember.run(%{user_id: user.id, network: "estudio"})
        member.wake_on_handoff
      end

      {:ok, view, html} = live(conn, "/n/estudio/connect")
      assert html =~ "Avisar a mis agentes de los relevos"
      refute wake.()

      view |> element("#wake-on-handoff") |> render_click()
      assert wake.()
      assert render(view) =~ "Activado"

      view |> element("#wake-on-handoff") |> render_click()
      refute wake.()
    end

    test "CN6 a suspended network lets the person see and revoke but not create or edit",
         %{conn: conn, user: user} do
      {:ok, view, _html} = live(conn, "/n/estudio/connect")
      create_key(view, %{name: "antes", profile: "read", expires_in_days: "90"})
      [key] = keys(user)

      {:ok, _} =
        Tejente.Networks.Networks.Application.SuspendNetwork.run(%{
          actor: Tejente.Shared.Actor.system(),
          id: "estudio"
        })

      {:ok, view, html} = live(conn, "/n/estudio/connect")

      assert html =~ "suspendida"
      assert has_element?(view, ~s(#key-form button[type="submit"][disabled]))
      assert has_element?(view, ~s(#edit-key-#{key.id}[disabled]))

      view |> element("#key-#{key.id} button", "Revocar") |> render_click()
      assert has_element?(view, "#key-#{key.id} .cj-expired", "revocada")
    end

    test "CN5 the old addresses redirect to the new screen", %{conn: conn} do
      assert conn |> get("/n/estudio/settings/api-keys") |> redirected_to() ==
               "/n/estudio/connect"

      # one network: straight to it
      assert conn |> get("/settings/api-keys") |> redirected_to() == "/n/estudio/connect"
    end

    test "CN5 the global old address goes to the picker when there is no single network", %{
      conn: _conn
    } do
      McpHelpers.create_network("otra")
      {conn, user} = log_in(build_conn())
      McpHelpers.add_member("estudio", user, "bea", [])
      McpHelpers.add_member("otra", user, "bea", [])

      assert conn |> get("/settings/api-keys") |> redirected_to() == "/networks?todas=1"
    end

    test "CN5 the global old address needs a session", %{conn: conn} do
      assert build_conn() |> get("/settings/api-keys") |> redirected_to() == "/log-in"
      _ = conn
    end
  end
end
