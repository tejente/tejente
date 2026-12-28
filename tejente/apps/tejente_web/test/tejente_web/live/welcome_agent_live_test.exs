defmodule TejenteWeb.WelcomeAgentLiveTest do
  # ON28–ON42: step 1 of the onboarding of a network, where its administrator connects a first agent.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Accounts.ApiKeys.Application.{CreateApiKey, ListApiKeys, RevokeApiKey}
  alias Tejente.Accounts.ApiKeys.Infrastructure.Persistence.EctoApiKeyRepository
  alias Tejente.Accounts.OAuth.{RecordConnection, RevokeConnection}
  alias Tejente.Networks.Memberships.Application.SetNetworkAdmin
  alias Tejente.Networks.Networks.Application.SuspendNetwork
  alias Tejente.Shared.Actor
  alias TejenteWeb.Test.{McpHelpers, OAuthFlow}

  import TejenteWeb.Test.NetworkMailHelpers

  @agent "/n/estudio/welcome"
  @invite "/n/estudio/welcome/invite"
  @old "/n/estudio/welcome/agent"

  # the store of keys, counting the reads of the page and failing them on demand
  defmodule WatchedKeys do
    @behaviour Tejente.Accounts.ApiKeys.Domain.ApiKeyRepository

    alias EctoApiKeyRepository, as: Real

    def list_by_owner(owner, network) do
      %{test: test, broken: broken} = Application.get_env(:tejente_web, __MODULE__)
      send(test, :keys_read)
      if broken, do: raise(DBConnection.ConnectionError, "the database is gone")
      Real.list_by_owner(owner, network)
    end

    defdelegate save(key), to: Real
    defdelegate search(id), to: Real
    defdelegate search_by_prefix(prefix), to: Real
    defdelegate list_by_network(network), to: Real
    defdelegate list_available(network, owners), to: Real
    defdelegate touch(id, at), to: Real
  end

  setup %{conn: conn} do
    McpHelpers.create_network("estudio", McpHelpers.areas(), onboarding: :pending)
    {conn, ana} = log_in(conn)
    McpHelpers.add_member("estudio", ana, "ana", ["role:admin"], true)
    %{conn: conn, ana: ana}
  end

  defp put_env(app, key, value) do
    previous = Application.fetch_env(app, key)
    Application.put_env(app, key, value)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(app, key, value)
        :error -> Application.delete_env(app, key)
      end
    end)
  end

  defp watch_keys(broken \\ false) do
    put_env(:tejente_web, WatchedKeys, %{test: self(), broken: broken})
    deps = Application.fetch_env!(:tejente_accounts, Tejente.Accounts.ApiKeys)

    put_env(
      :tejente_accounts,
      Tejente.Accounts.ApiKeys,
      Keyword.put(deps, :repository, WatchedKeys)
    )
  end

  defp open(conn, path \\ @agent) do
    {:ok, view, html} = live(conn, path)
    {view, html}
  end

  defp create(view, name \\ "Agente de Ana") do
    view |> element("#welcome-agent-form") |> render_submit(%{"name" => name})
  end

  defp pick(view, client),
    do: view |> element(~s(#clients button[data-client="#{client}"])) |> render_click()

  defp token(html) do
    case Regex.run(~r/ak_[a-z2-7]{8}_[\w-]+/, html) do
      [token] -> token
      nil -> flunk("no key on the page")
    end
  end

  defp keys(user, network \\ "estudio") do
    {:ok, keys} = ListApiKeys.run(%{actor: Actor.user(user.id, []), network: network})
    keys
  end

  defp key(user, name), do: Enum.find(keys(user), &(&1.name == name))

  defp use_key(id),
    do: :ok = EctoApiKeyRepository.touch(%{value: id}, DateTime.utc_now())

  defp expire_key(id) do
    %{num_rows: 1} =
      Tejente.Accounts.Shared.Infrastructure.Repo.query!(
        "UPDATE accounts.api_keys SET expires_at = now() - interval '1 second' WHERE id = $1",
        [Ecto.UUID.dump!(id)]
      )
  end

  defp new_key(user, name, network, opts \\ []) do
    {:ok, %{id: id, token: token}} =
      CreateApiKey.run(%{
        id: Ecto.UUID.generate(),
        name: name,
        network: network,
        full: Keyword.get(opts, :full, true),
        permissions: Keyword.get(opts, :permissions, []),
        expires_in_days: Keyword.get(opts, :days, 90),
        actor: user.actor,
        admin_of: network
      })

    %{id: id, token: token}
  end

  defp connect_oauth(user, name, network \\ "estudio") do
    {:ok, %{id: id}} =
      RecordConnection.run(%{
        user_id: user.id,
        network: network,
        client_id: Ecto.UUID.generate(),
        client_name: name,
        scopes: ["full", "net:" <> network]
      })

    id
  end

  defp poll(view) do
    send(view.pid, :poll)
    render(view)
  end

  defp connected?(view), do: has_element?(view, "#agent-connected")
  defp listening?(view), do: has_element?(view, "#agent-listening")

  # the page changes on its own: looks until it has, for at most `ms`
  defp eventually(view, fun, ms) do
    deadline = System.monotonic_time(:millisecond) + ms
    wait(view, fun, deadline)
  end

  defp wait(view, fun, deadline) do
    cond do
      fun.(view) ->
        true

      System.monotonic_time(:millisecond) > deadline ->
        false

      true ->
        Process.sleep(50)
        wait(view, fun, deadline)
    end
  end

  defp pending?(conn),
    do: match?({:error, {:live_redirect, %{to: "/n/estudio/welcome"}}}, live(conn, "/n/estudio"))

  describe "access" do
    test "ON28 Continue leads to step 2, and entering the network from it ends the onboarding",
         %{conn: conn, ana: ana} do
      {view, _} = open(conn)
      create(view)
      use_key(key(ana, "Agente de Ana").id)
      poll(view)

      assert {:error, {:live_redirect, %{to: @invite}}} =
               view |> element("#agent-continue") |> render_click()

      assert pending?(conn)
      {:ok, invite, _} = live(conn, @invite)

      assert {:error, {:live_redirect, %{to: "/n/estudio"}}} =
               invite |> element("#welcome-later") |> render_click()

      assert {:ok, _, _} = live(conn, "/n/estudio")
    end

    test "ON28 \"later\" ends it and enters the network", %{conn: conn} do
      {view, _} = open(conn)

      assert {:error, {:live_redirect, %{to: "/n/estudio"}}} =
               view |> element("#agent-later") |> render_click()

      assert {:ok, _, _} = live(conn, "/n/estudio")
      assert {:error, {:live_redirect, %{to: "/n/estudio"}}} = live(conn, @agent)
    end

    test "ON28 a member, the instance account and a suspended network do not get the page", %{
      conn: conn
    } do
      {luis, user} = log_in(build_conn())
      McpHelpers.add_member("estudio", user, "luis", [])
      assert {:error, {:live_redirect, %{to: "/n/estudio"}}} = live(luis, @agent)
      assert {:error, {:live_redirect, %{to: "/n/estudio"}}} = live(luis, @invite)

      {instance, _} = log_in(build_conn(), ["instance_admin"])
      assert {:error, {:redirect, %{to: "/networks"}}} = live(instance, @agent)
      assert {:error, {:redirect, %{to: "/networks"}}} = live(instance, @invite)

      {:ok, _} = SuspendNetwork.run(%{actor: Actor.system(), id: "estudio"})
      assert {:error, {:live_redirect, %{to: "/n/estudio"}}} = live(conn, @agent)
    end

    test "ON28 one who stops being an administrator on the page creates no key", %{
      conn: conn,
      ana: ana
    } do
      {_, eva} = log_in(build_conn())
      McpHelpers.add_member("estudio", eva, "eva", [], true)
      {view, _} = open(conn)

      {:ok, _} =
        SetNetworkAdmin.run(%{
          actor: Actor.user(eva.id, []),
          network: "estudio",
          actor_id: "ana",
          admin: false
        })

      assert {:error, {:live_redirect, %{to: "/n/estudio"}}} = create(view)
      assert keys(ana) == []
    end

    test "ON28 a second tab opened before the end does not fail", %{conn: conn} do
      {first, _} = open(conn)
      {second, _} = open(conn)

      assert {:error, {:live_redirect, %{to: "/n/estudio"}}} =
               first |> element("#agent-later") |> render_click()

      assert {:error, {:live_redirect, %{to: "/n/estudio"}}} =
               second |> element("#agent-later") |> render_click()
    end
  end

  describe "the key" do
    test "ON29 offers the clients that take a key first, and names the agent", %{conn: conn} do
      {view, html} = open(conn)

      assert has_element?(view, ~s(#welcome-steps li[aria-current="step"]), "Conectar tu agente")

      assert has_element?(
               view,
               ~s(#welcome-steps li[data-state="pending"]),
               "Invitar a tu equipo"
             )

      assert has_element?(view, ~s(button[data-client="claude_code"][aria-pressed="true"]))
      assert has_element?(view, ~s(input#agent-name[value="Agente de ana"]))
      assert html =~ "podrá hacer en esta red lo mismo que tú. Caduca en 90 días."

      assert Regex.scan(~r/data-client="(\w+)"/, html, capture: :all_but_first) |> List.flatten() ==
               ~w(claude_code codex gemini_cli cursor vscode opencode other claude chatgpt)
    end

    test "ON29 creates one full key of 90 days for this network with the name, also if sent twice",
         %{conn: conn, ana: ana} do
      {view, _} = open(conn)
      pick(view, "codex")
      html = create(view, "Mi Codex")
      render_hook(view, "create", %{"name" => "Mi Codex"})

      assert [key] = keys(ana)
      assert %{name: "Mi Codex", full: true, network_id: "estudio", permissions: []} = key
      assert DateTime.diff(key.expires_at, key.inserted_at, :day) == 90
      assert html =~ token(html)
      assert html =~ "codex mcp add estudio-network"
      assert html =~ "no se volverá a mostrar"
      assert listening?(view)
      assert has_element?(view, "#agent-listening", "Mi Codex")
      assert has_element?(view, ~s(button[aria-label="Copiar lo que hay que pegar"]))
      # a change of language would reload and lose the secret
      refute has_element?(view, "#language-picker")
    end

    test "ON29 an empty name, or a long one, is refused and nothing is created", %{
      conn: conn,
      ana: ana
    } do
      {view, _} = open(conn)

      assert create(view, "   ") =~ "Escribe un nombre para tu agente"
      assert create(view, String.duplicate("a", 81)) =~ "como mucho 80"
      render_hook(view, "create", %{"name" => %{"a" => "b"}})
      assert keys(ana) == []
    end

    test "ON30 the address carries no key, and a reload keeps listening without showing it", %{
      conn: conn,
      ana: ana
    } do
      {view, _} = open(conn)
      html = create(view)
      token = token(html)
      path = assert_patch(view)

      [_, prefix, secret] = String.split(token, "_", parts: 3)
      refute path =~ secret
      refute path =~ prefix

      {again, html} = open(conn, path)
      refute html =~ secret
      refute render(again) =~ secret
      refute html =~ "ak_"
      assert listening?(again)
      assert has_element?(again, "#agent-listening", "Agente de Ana")
      assert has_element?(again, "#agent-another")
      assert has_element?(again, "#language-picker")
      assert length(keys(ana)) == 1
    end

    test "ON30 another key, after a reload, revokes the unused one, which it names first", %{
      conn: conn,
      ana: ana
    } do
      {view, _} = open(conn)
      create(view, "Primero")
      {again, _} = open(conn, assert_patch(view))

      html = again |> element("#agent-another") |> render_click()
      assert has_element?(again, "#agent-replaces", "Primero")
      assert html =~ "se revocará"
      assert [%{revoked_at: nil}] = keys(ana)

      create(again, "Segundo")
      assert key(ana, "Primero").revoked_at
      assert key(ana, "Segundo").revoked_at == nil
      assert listening?(again)
      assert has_element?(again, "#agent-listening", "Segundo")
    end

    test "ON30 a used key is kept when another is created", %{conn: conn, ana: ana} do
      {view, _} = open(conn)
      create(view, "Primero")
      {again, _} = open(conn, assert_patch(view))
      again |> element("#agent-another") |> render_click()

      # used between the last look of the page and the click
      use_key(key(ana, "Primero").id)
      create(again, "Segundo")

      assert key(ana, "Primero").revoked_at == nil
      assert key(ana, "Segundo")
    end

    test "ON29 the key is shown even when the store fails right after creating it", %{
      conn: conn,
      ana: ana
    } do
      {view, _} = open(conn)
      watch_keys(true)

      html = create(view, "  Agente  ")

      assert html =~ token(html)
      assert listening?(view)
      assert has_element?(view, "#agent-listening", "Agente")
      put_env(:tejente_web, WatchedKeys, %{test: self(), broken: false})
      assert [%{name: "Agente"}] = keys(ana)
    end

    test "ON30 a revocation the store fails is said, and the new key is shown", %{
      conn: conn,
      ana: ana
    } do
      {view, _} = open(conn)
      create(view, "Primero")
      {again, _} = open(conn, assert_patch(view))
      again |> element("#agent-another") |> render_click()
      watch_keys(true)

      {html, log} = ExUnit.CaptureLog.with_log(fn -> create(again, "Segundo") end)

      assert html =~ token(html)
      assert html =~ "No se ha podido revocar «Primero»"
      refute log =~ token(html)
      put_env(:tejente_web, WatchedKeys, %{test: self(), broken: false})
      assert key(ana, "Primero").revoked_at == nil
      assert key(ana, "Segundo")
    end

    test "ON30 choosing another assistant in that form leaves the text of the wait as it was", %{
      conn: conn
    } do
      {view, _} = open(conn)
      pick(view, "codex")
      create(view, "Primero")
      {again, _} = open(conn, assert_patch(view))
      refute has_element?(again, "#welcome-agent-form")

      again |> element("#agent-another") |> render_click()
      # the focus goes to the form that has just appeared
      assert has_element?(again, ~s(#welcome-agent-form[phx-mounted*="#agent-name"]))
      pick(again, "cursor")

      assert has_element?(again, "#agent-listening", "Abre Codex")
      assert has_element?(again, "#agent-listening", "Primero")
    end

    test "ON29 the refusal of a name is read with the field", %{conn: conn} do
      {view, _} = open(conn)
      refute has_element?(view, "#welcome-agent-form[phx-mounted]")
      assert has_element?(view, ~s(#agent-name[aria-describedby="agent-name-hint"]))

      create(view, "")

      assert has_element?(view, "#agent-name-error", "Escribe un nombre")

      assert has_element?(
               view,
               ~s(#agent-name[aria-describedby="agent-name-error agent-name-hint"])
             )
    end

    test "ON31 an address with anything else than the key it created is ignored", %{
      conn: conn,
      ana: ana
    } do
      ci = new_key(ana, "CI", "estudio")
      McpHelpers.create_network("otra")
      McpHelpers.add_member("otra", ana, "ana", [], true)
      {_, luis} = log_in(build_conn())
      McpHelpers.add_member("estudio", luis, "luis", [], true)

      theirs = new_key(luis, "Luis", "estudio")
      elsewhere = new_key(ana, "Otra", "otra")
      read = new_key(ana, "Read", "estudio", full: false, permissions: ["knowledge.claim.read"])
      short = new_key(ana, "Short", "estudio", days: 30)
      revoked = new_key(ana, "Revoked", "estudio")
      :ok = RevokeApiKey.run(%{id: revoked.id, actor: ana.actor})

      ref = &TejenteWeb.WelcomeAgentLive.ref(ana.id, "estudio", &1, "codex")

      addresses =
        ["nonsense", "", ci.id] ++
          Enum.map([theirs.id, elsewhere.id, read.id, short.id, revoked.id, "not-an-id"], ref) ++
          [
            TejenteWeb.WelcomeAgentLive.ref(luis.id, "estudio", theirs.id, "codex"),
            TejenteWeb.WelcomeAgentLive.ref(ana.id, "otra", elsewhere.id, "codex")
          ]

      for address <- addresses do
        {view, html} = open(conn, @agent <> "?" <> URI.encode_query(%{"key" => address}))

        assert has_element?(view, "#welcome-agent-form"), address
        refute listening?(view)
        refute has_element?(view, "#agent-replaces")
        for name <- ~w(CI Luis Otra Read Short Revoked), do: refute(html =~ ">#{name}<")
      end

      assert {view, _} = open(conn, @agent <> "?key[a]=b&wait=1")
      assert has_element?(view, "#welcome-agent-form")

      # no address revokes anything, and creating from one of these revokes nothing
      create(view)
      assert Enum.count(keys(ana), & &1.revoked_at) == 1
      assert pending?(conn)
    end

    test "ON29 a crash of the page prints no key", %{conn: conn} do
      {view, _} = open(conn)
      token = view |> create("Agente secreto") |> token()

      # the whole state: cut short, what is looked for may be in the part left out
      level = Logger.level()
      truncate = Application.get_env(:logger, :truncate, 8096)
      inspect_opts = Application.get_env(:logger, :translator_inspect_opts, [])

      Logger.configure(
        level: :debug,
        truncate: :infinity,
        translator_inspect_opts: [limit: :infinity]
      )

      on_exit(fn ->
        Logger.configure(
          level: level,
          truncate: truncate,
          translator_inspect_opts: inspect_opts
        )
      end)

      Process.flag(:trap_exit, true)

      log =
        ExUnit.CaptureLog.capture_log([level: :debug], fn ->
          ref = Process.monitor(view.pid)
          GenServer.cast(view.pid, :boom)
          assert_receive {:DOWN, ^ref, :process, _, _}, 5_000
          Logger.flush()
        end)

      Logger.configure(level: level)

      [_, _, secret] = String.split(token, "_", parts: 3)
      assert log =~ "Agente secreto"
      refute log =~ secret
    end
  end

  describe "coming back" do
    defp comes_back(conn) do
      assert {:error, {:live_redirect, %{to: "/n/estudio/welcome"}}} = live(conn, "/n/estudio")
      assert {:error, {:live_redirect, %{to: @invite}}} = live(conn, @agent)
      assert redirected_to(get(conn, @agent)) == @invite
      assert {:ok, _, _} = live(conn, @invite)
    end

    test "ON42 with a full key that has been used, to the invitation", %{conn: conn, ana: ana} do
      use_key(new_key(ana, "CI", "estudio").id)

      comes_back(conn)
    end

    test "ON42 with an OAuth connection, to the invitation", %{conn: conn, ana: ana} do
      connect_oauth(ana, "Claude de Ana")

      comes_back(conn)
    end

    test "ON42 keys and connections that are not the agent of this person here skip nothing",
         %{conn: conn, ana: ana} do
      McpHelpers.create_network("otra")
      McpHelpers.add_member("otra", ana, "ana", [], true)
      {_, luis} = log_in(build_conn())
      McpHelpers.add_member("estudio", luis, "luis", [], true)

      new_key(ana, "Unused", "estudio")
      use_key(new_key(luis, "Luis", "estudio").id)
      use_key(new_key(ana, "Elsewhere", "otra").id)
      read = new_key(ana, "Read", "estudio", full: false, permissions: ["knowledge.claim.read"])
      use_key(read.id)
      revoked = new_key(ana, "Revoked", "estudio")
      use_key(revoked.id)
      :ok = RevokeApiKey.run(%{id: revoked.id, actor: ana.actor})
      connect_oauth(luis, "Theirs")
      connect_oauth(ana, "Elsewhere", "otra")
      expired = new_key(ana, "Expired", "estudio")
      use_key(expired.id)
      expire_key(expired.id)
      gone = connect_oauth(ana, "Gone")
      {:ok, _} = RevokeConnection.run(%{user_id: ana.id, connection_id: gone})

      {view, _} = open(conn)
      assert has_element?(view, "#welcome-agent-form")
    end

    test "ON42 an address with a reference stays, whatever the person has", %{
      conn: conn,
      ana: ana
    } do
      {view, _} = open(conn)
      create(view)
      path = assert_patch(view)
      use_key(key(ana, "Agente de Ana").id)

      {again, _} = open(conn, path)
      assert connected?(again)
    end

    test "ON22 the invitation shows step 1 done only to who has an agent here", %{
      conn: conn,
      ana: ana
    } do
      conn = Plug.Conn.put_req_header(conn, "accept-language", "en")
      first = "#welcome-steps li:first-child"
      new = new_key(ana, "Unused", "estudio")

      {:ok, view, _} = live(conn, @invite)
      assert has_element?(view, first <> ~s([data-state="pending"]), "Pending")
      assert has_element?(view, first <> " .cj-step-number", "1")
      assert has_element?(view, ~s(#welcome-steps li:last-child[aria-current="step"]), "Now")

      use_key(new.id)
      {:ok, view, _} = live(conn, @invite)
      assert has_element?(view, first <> ~s([data-state="done"]), "Done")
      assert has_element?(view, first <> " .cj-step-number", "✓")
    end

    test "ON28 the old address of this step leads to it and waits for the same key", %{
      conn: conn,
      ana: ana
    } do
      {view, _} = open(conn)
      secret = view |> create() |> token() |> String.split("_", parts: 3) |> List.last()
      "/n/estudio/welcome?" <> query = assert_patch(view)

      assert redirected_to(get(conn, @old)) == @agent
      to = redirected_to(get(conn, @old <> "?" <> query))
      assert to == @agent <> "?" <> query
      refute to =~ secret

      {again, html} = open(conn, to)
      refute html =~ secret
      assert listening?(again)
      assert has_element?(again, "#agent-listening", "Agente de Ana")
      assert length(keys(ana)) == 1
    end
  end

  describe "listening" do
    setup do
      McpHelpers.start_server()
    end

    test "ON32 a real MCP call with the key shows it connected, and the onboarding goes on", %{
      conn: conn,
      port: port
    } do
      {view, _} = open(conn)
      token = view |> create() |> token()
      assert listening?(view)
      assert has_element?(view, "#agent-status[role=status]", "Escuchando")

      assert %{error?: false} = McpHelpers.call(port, token, "estudio", "whoami", %{})

      # nothing is done to the page
      assert eventually(view, &connected?/1, 5_000)
      html = render(view)
      assert has_element?(view, "#agent-status[role=status]", "Conectado. Agente de Ana")
      assert has_element?(view, "#agent-connected", "Agente de Ana acaba de entrar")
      assert has_element?(view, "#agent-facts", "Agente de Ana")
      assert has_element?(view, "#agent-facts", "ana")
      assert has_element?(view, "#agent-facts", "Los tuyos")
      assert has_element?(view, "#agent-facts", "En 90 días")

      assert has_element?(
               view,
               "#first-request",
               "Ayuda a que nuestra red dé su primera respuesta útil"
             )

      assert has_element?(view, ~s(button[aria-label="Copiar la primera petición"]))
      assert has_element?(view, ~s(#welcome-steps li[data-state="done"]), "Conectar tu agente")
      refute html =~ "ak_"
      refute has_element?(view, "#agent-later")
      assert pending?(conn)

      assert {:error, {:live_redirect, %{to: @invite}}} =
               view |> element("#agent-continue") |> render_click()
    end

    test "ON32 a call with another key, or of another person, does not", %{
      conn: conn,
      ana: ana,
      port: port
    } do
      other = new_key(ana, "CI", "estudio")
      theirs = McpHelpers.member("estudio", "luis", :person, [], nil, true)
      {view, _} = open(conn)
      create(view)

      for token <- [other.token, theirs] do
        assert %{error?: false} = McpHelpers.call(port, token, "estudio", "whoami", %{})
      end

      poll(view)
      assert listening?(view)
      assert pending?(conn)
    end

    test "ON32 a key used while the page was closed is shown connected on reload", %{
      conn: conn,
      ana: ana
    } do
      {view, _} = open(conn)
      create(view)
      path = assert_patch(view)
      GenServer.stop(view.pid)
      use_key(key(ana, "Agente de Ana").id)

      {again, _} = open(conn, path)
      assert connected?(again)
      assert pending?(conn)
    end

    test "ON28 Continue after the network was suspended goes to the network", %{
      conn: conn,
      ana: ana
    } do
      {view, _} = open(conn)
      create(view)
      {:ok, _} = SuspendNetwork.run(%{actor: Actor.system(), id: "estudio"})
      use_key(key(ana, "Agente de Ana").id)

      poll(view)
      assert connected?(view)

      assert {:error, {:live_redirect, %{to: @invite}}} =
               view |> element("#agent-continue") |> render_click()

      assert {:error, {:live_redirect, %{to: "/n/estudio"}}} = live(conn, @invite)
    end

    test "ON33 looks on its own, only while it waits, and stops when connected or closed", %{
      conn: conn,
      ana: ana
    } do
      put_env(:tejente_web, :agent_poll_ms, 50)
      watch_keys()
      {view, _} = open(conn)
      # the reads of arriving (ON42)
      drain()
      refute_receive :keys_read, 200

      create(view)
      for _ <- 1..3, do: assert_receive(:keys_read, 1_000)

      use_key(key(ana, "Agente de Ana").id)
      assert eventually(view, &connected?/1, 2_000)
      drain()
      refute_receive :keys_read, 300
    end

    test "ON33 stops when the page is closed", %{conn: conn} do
      put_env(:tejente_web, :agent_poll_ms, 50)
      watch_keys()
      {view, _} = open(conn)
      create(view)
      assert_receive :keys_read, 1_000

      GenServer.stop(view.pid)
      drain()
      refute_receive :keys_read, 300
    end

    test "ON33 a failing database does not kill the page", %{conn: conn, ana: ana} do
      {view, _} = open(conn)
      create(view)
      id = key(ana, "Agente de Ana").id
      watch_keys(true)

      log = ExUnit.CaptureLog.capture_log(fn -> poll(view) end)
      assert log =~ "could not look for the agent"
      assert listening?(view)

      put_env(:tejente_web, WatchedKeys, %{test: self(), broken: false})
      use_key(id)
      poll(view)
      assert connected?(view)
    end

    test "ON30 a key revoked meanwhile gives the form back", %{conn: conn, ana: ana} do
      {view, _} = open(conn)
      create(view)
      :ok = RevokeApiKey.run(%{id: key(ana, "Agente de Ana").id, actor: ana.actor})

      poll(view)
      refute listening?(view)
      assert has_element?(view, "#welcome-agent-form")
    end
  end

  describe "with the e-mail" do
    defp wait_for(view, client) do
      pick(view, client)
      view |> element("#welcome-agent-form") |> render_submit(%{})
    end

    test "ON34 Claude and ChatGPT create no key, show the address and see a new connection", %{
      conn: conn,
      ana: ana
    } do
      OAuthFlow.pilot(["estudio"])
      {view, _} = open(conn)
      connect_oauth(ana, "Old")

      pick(view, "claude")
      refute has_element?(view, "#agent-name")
      html = view |> element("#welcome-agent-form") |> render_submit(%{})

      assert keys(ana) == []
      assert html =~ "/n/estudio/mcp"
      assert listening?(view)
      poll(view)
      assert listening?(view)

      {_, luis} = log_in(build_conn())
      McpHelpers.add_member("estudio", luis, "luis", [], true)
      connect_oauth(luis, "Theirs")
      McpHelpers.create_network("otra")
      McpHelpers.add_member("otra", ana, "ana", [], true)
      connect_oauth(ana, "Elsewhere", "otra")
      poll(view)
      assert listening?(view)

      connect_oauth(ana, "Claude de Ana")
      poll(view)

      assert connected?(view)
      # ON34: consent is recorded before any call: it is connected, it has not entered yet
      assert has_element?(view, "#agent-connected", "Claude de Ana ya puede entrar en estudio")
      refute render(view) =~ "acaba de entrar"
      refute render(view) =~ "ya está dentro"
      assert has_element?(view, "#agent-facts", "Claude de Ana")
      assert has_element?(view, "#agent-facts", "Hasta que lo desconectes")
      assert pending?(conn)
    end

    test "ON34 a reload keeps the baseline: an old connection is not new, one made meanwhile is",
         %{
           conn: conn,
           ana: ana
         } do
      OAuthFlow.pilot(["estudio"])
      {view, _} = open(conn)
      connect_oauth(ana, "Old")
      wait_for(view, "chatgpt")
      path = assert_patch(view)

      {again, _} = open(conn, path)
      assert listening?(again)
      GenServer.stop(again.pid)

      connect_oauth(ana, "New one")
      {again, _} = open(conn, path)
      assert connected?(again)
      assert has_element?(again, "#agent-facts", "New one")
    end

    test "ON34 another assistant can be chosen while it waits", %{conn: conn} do
      OAuthFlow.pilot(["estudio"])
      {view, _} = open(conn)
      wait_for(view, "claude")
      view |> element("#agent-change") |> render_click()

      refute listening?(view)
      assert has_element?(view, "#welcome-agent-form")
    end

    for {reason, pilot, mail, sentence} <- [
          {"mail", ["estudio"], false, "esta instalación aún no lo tiene configurado"},
          {"OAuth", [], true, "esta red no lo tiene activado"}
        ] do
      test "ON35 Claude and ChatGPT are disabled without #{reason}, also to a forged event", %{
        conn: conn,
        ana: ana
      } do
        OAuthFlow.pilot(unquote(pilot))

        unless unquote(mail),
          do: put_env(:tejente_web, TejenteWeb.Mail, adapter: TejenteWeb.Mail.None)

        {view, html} = open(conn)

        for client <- ~w(claude chatgpt) do
          assert has_element?(view, ~s(button[data-client="#{client}"][disabled]))
          render_hook(view, "pick_client", %{"client" => client})
          assert has_element?(view, ~s(button[data-client="claude_code"][aria-pressed="true"]))
        end

        assert html =~ unquote(sentence)
        render_hook(view, "create", %{"client" => "claude", "name" => "x"})
        assert [%{name: "x"}] = keys(ana)
      end
    end

    test "ON30 asking for Claude instead of another key names and revokes the unused one", %{
      conn: conn,
      ana: ana
    } do
      OAuthFlow.pilot(["estudio"])
      {view, _} = open(conn)
      create(view, "Primero")
      {again, _} = open(conn, assert_patch(view))
      again |> element("#agent-another") |> render_click()
      pick(again, "claude")

      assert has_element?(again, "#agent-replaces", "Primero")
      assert has_element?(again, "#agent-listening", "Primero")
      again |> element("#welcome-agent-form") |> render_submit(%{})

      assert key(ana, "Primero").revoked_at
      assert length(keys(ana)) == 1
      assert has_element?(again, "#agent-listening", "Claude")
    end

    test "ON30 asking for Claude keeps a key that was used", %{conn: conn, ana: ana} do
      OAuthFlow.pilot(["estudio"])
      {view, _} = open(conn)
      create(view, "Primero")
      {again, _} = open(conn, assert_patch(view))
      again |> element("#agent-another") |> render_click()
      pick(again, "claude")

      use_key(key(ana, "Primero").id)
      again |> element("#welcome-agent-form") |> render_submit(%{})

      assert key(ana, "Primero").revoked_at == nil
    end

    test "ON35 the mail of the network is enough for Claude and ChatGPT", %{conn: conn, ana: ana} do
      OAuthFlow.pilot(["estudio"])
      restore_mail()
      instance_mail()
      own_mail("estudio", ana)
      no_instance_mail()

      {view, _} = open(conn)

      for client <- ~w(claude chatgpt) do
        refute has_element?(view, ~s(button[data-client="#{client}"][disabled]))
      end
    end

    test "ON35 ML10 in several networks with no mail of the instance, no PIN would arrive", %{
      conn: conn,
      ana: ana
    } do
      McpHelpers.create_network("taller", [])
      McpHelpers.add_member("taller", ana, "ana")
      OAuthFlow.pilot(["estudio"])
      restore_mail()
      instance_mail()
      own_mail("estudio", ana)
      no_instance_mail()

      {view, html} = open(conn)

      for client <- ~w(claude chatgpt) do
        assert has_element?(view, ~s(button[data-client="#{client}"][disabled]))
      end

      assert html =~ "perteneces a varias redes"

      instance_mail()
      {view, html} = open(conn)
      refute has_element?(view, ~s(button[data-client="claude"][disabled]))
      refute html =~ "perteneces a varias redes"
    end

    test "ON35 mail lost while the page is open is seen when it is asked for", %{
      conn: conn,
      ana: ana
    } do
      OAuthFlow.pilot(["estudio"])
      {view, _} = open(conn)
      pick(view, "claude")
      put_env(:tejente_web, TejenteWeb.Mail, adapter: TejenteWeb.Mail.None)

      html = view |> element("#welcome-agent-form") |> render_submit(%{})

      refute listening?(view)
      assert html =~ "esta instalación aún no lo tiene configurado"
      assert has_element?(view, ~s(button[data-client="claude"][disabled]))
      assert has_element?(view, ~s(button[data-client="claude_code"][aria-pressed="true"]))
      assert keys(ana) == []
    end

    test "ON35 a waiting address is ignored once OAuth is off", %{conn: conn} do
      OAuthFlow.pilot(["estudio"])
      {view, _} = open(conn)
      wait_for(view, "claude")
      path = assert_patch(view)

      OAuthFlow.pilot([])
      {again, _} = open(conn, path)
      refute listening?(again)
    end
  end

  defp drain do
    receive do
      :keys_read -> drain()
    after
      0 -> :ok
    end
  end
end
