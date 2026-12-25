defmodule TejenteWeb.OpenRegistrationTest do
  # OR1-OR9, AUTH11: a stranger registers and creates a network of their own, while the instance has it open.
  use TejenteWeb.Test.ConnCase, async: false

  import ExUnit.CaptureLog
  import TejenteWeb.Test.OpenRegistrationHelpers

  alias Tejente.Accounts.Users.Application.FindUserIdByEmail
  alias Tejente.Networks.Networks.Application.DeleteNetwork
  alias Tejente.Networks.Shared.Infrastructure.Repo
  alias Tejente.Shared.Actor
  alias TejenteWeb.Test.{McpHelpers, NetworkAiKeyHelpers, NetworkMailHelpers}

  @block "¿Quieres probar Tejente?"
  @code_refused "El código no es válido"

  defp email, do: "#{McpHelpers.unique("ana")}@estudio.example"

  # the limit of codes is per address too, and every test comes from the same one
  setup %{conn: conn} do
    %{conn: put_req_header(conn, "x-forwarded-for", McpHelpers.unique("ip"))}
  end

  defp user_id(email) do
    case FindUserIdByEmail.run(%{actor: Actor.system(), email: email}) do
      {:ok, id} -> id
      _ -> nil
    end
  end

  defp rows(sql), do: Repo.query!(sql).rows

  defp signed_up(conn, email \\ email()) do
    conn = account(conn, email)
    assert redirected_to(conn) == "/sign-up/network"
    recycle(conn)
  end

  defp to(conn), do: conn |> get("/") |> redirected_to()

  describe "closed" do
    test "AUTH11 OR1 the front page is as it was and nobody registers", %{conn: conn} do
      conditions()
      html = conn |> get("/log-in") |> html_response(200)
      refute html =~ @block
      assert html =~ "¿No tienes cuenta?" or html =~ "invitación de tu organización"

      assert conn |> get("/sign-up") |> redirected_to() == "/"
      {answer, mail} = {post(conn, "/sign-up/code", %{"user" => %{"email" => email()}}), nil}
      assert redirected_to(answer) == "/"
      assert mail == nil
      refute_received {:mail, _}

      someone = email()

      answer =
        post(conn, "/sign-up", %{"user" => %{"email" => someone, "password" => password()}})

      assert redirected_to(answer) == "/"
      assert user_id(someone) == nil
    end

    test "OR8 a signed-in person with no network is told as today, and cannot create one", %{
      conn: conn
    } do
      {conn, _} = log_in(conn)
      assert to(conn) == "/networks"
      {:ok, view, _} = live(conn, "/networks")
      assert has_element?(view, "#no-networks")
      refute has_element?(view, "#own-network")
      assert {:error, {:redirect, %{to: "/networks"}}} = live(conn, "/sign-up/network")
    end

    test "OR2 if the mail goes away later, it behaves as closed", %{conn: conn} do
      open_registration()
      assert conn |> get("/log-in") |> html_response(200) =~ @block
      put_web(TejenteWeb.Mail, adapter: TejenteWeb.Mail.None, public_url: "http://localhost")
      refute conn |> get("/log-in") |> html_response(200) =~ @block
      assert conn |> get("/sign-up") |> redirected_to() == "/"
    end

    test "OR4 full, the front page offers nothing and the page says why", %{conn: conn} do
      open_registration(%{max_networks: 1})
      conn |> signed_up() |> network("Estudio Norte")
      refute build_conn() |> get("/log-in") |> html_response(200) =~ @block
      answer = get(build_conn(), "/sign-up")
      assert redirected_to(answer) == "/"
      assert Phoenix.Flash.get(answer.assigns.flash, :error) =~ "no caben más redes"
    end
  end

  describe "the account" do
    setup do
      open_registration()
    end

    test "OR7 step 1 says what is needed; the code reaches the address and opens step 2", %{
      conn: conn
    } do
      assert conn |> get("/log-in") |> html_response(200) =~ @block
      page = conn |> get("/sign-up") |> html_response(200)
      assert page =~ "clave de OpenRouter con saldo"
      assert page =~ "Paso 1 de 5"

      {page, mail} = ask(conn, email())
      html = html_response(page, 200)
      assert html =~ "Paso 2 de 5"
      [code] = Regex.run(~r/\b\d{6}\b/, mail.text)
      refute html =~ code
      refute mail.subject =~ code
      assert get_resp_header(page, "cache-control") == ["no-store"]

      # ON1: the page of the code survives a change of language
      assert page |> recycle() |> get("/sign-up/code") |> html_response(200) =~ "Paso 2 de 5"
    end

    test "OR7 an e-mail with an account gets the same page, and only its mail says so", %{
      conn: conn
    } do
      known = create_user()
      {new_page, _} = ask(conn, email())
      {page, mail} = ask(conn, known.email)
      assert page.status == new_page.status

      neutral = fn page ->
        page.resp_body
        |> String.replace(~r/value="[^"]*"/, "")
        |> String.replace(~r/content="[^"]*"/, "")
        |> String.replace(~r/[\w.-]+@[\w.-]+/, "")
      end

      assert neutral.(page) == neutral.(new_page)
      assert mail.text =~ "ya tiene una"
      refute mail.text =~ ~r/\b\d{6}\b/

      # nor does what is sent to step 2 tell them apart from a wrong code
      [_, id] = Regex.run(~r/name="user\[request_id\]" value="([^"]+)"/, page.resp_body)

      user = %{
        "email" => known.email,
        "request_id" => id,
        "code" => "123456",
        "name" => "Ana",
        "password" => password(),
        "terms" => "true",
        "legal_shown" => TejenteWeb.Test.LegalHelpers.shown()
      }

      answer = post(recycle(page), "/sign-up", %{"user" => user})
      assert html_response(answer, 422) =~ @code_refused
    end

    test "OR7 a wrong field spends no code and creates nothing; right, it signs in", %{conn: conn} do
      email = email()
      {page, mail} = ask(conn, email)
      [_, id] = Regex.run(~r/name="user\[request_id\]" value="([^"]+)"/, page.resp_body)
      [code] = Regex.run(~r/\b\d{6}\b/, mail.text)

      good = %{
        "email" => email,
        "request_id" => id,
        "code" => code,
        "name" => "Ana Ruiz",
        "password" => password(),
        "terms" => "true",
        "legal_shown" => TejenteWeb.Test.LegalHelpers.shown()
      }

      for {field, value} <- [{"password", "short"}, {"terms", nil}, {"name", ""}] do
        answer = post(recycle(page), "/sign-up", %{"user" => Map.put(good, field, value)})
        html = html_response(answer, 422)
        assert html =~ "user_#{field}-error"
        refute html =~ code
        refute html =~ password()
      end

      wrong = if code == "000000", do: "000001", else: "000000"
      answer = post(recycle(page), "/sign-up", %{"user" => %{good | "code" => wrong}})
      assert html_response(answer, 422) =~ @code_refused
      assert user_id(email) == nil

      answer = post(recycle(page), "/sign-up", %{"user" => good})
      assert redirected_to(answer) == "/sign-up/network"
      assert user_id(email)
      # signed in, the first steps are over
      assert answer |> recycle() |> get("/sign-up") |> redirected_to() == "/sign-up/network"
    end

    test "OR7 past the codes of an hour it says so, and the page of the code stays", %{conn: conn} do
      email = email()
      for _ <- 1..3, do: ask(conn, email)

      answer =
        post(conn, "/sign-up/code", %{"user" => %{"email" => email, "request_id" => "one"}})

      assert html_response(answer, 429) =~ "Paso 2 de 5"
    end
  end

  describe "the network" do
    setup do
      open_registration()
    end

    test "OR3 OR9 AIK6 from the front page to an agent that answers, with nobody of the instance",
         %{
           conn: conn
         } do
      email = email()

      log =
        capture_log([level: :debug], fn ->
          conn = signed_up(conn, email)
          assert network(conn, "Estudio Norte") == "/sign-up/mail/estudio-norte"
          send(self(), {:conn, conn})
        end)

      refute log =~ key()
      assert_received {:conn, conn}
      assert_received {:openrouter, "/key", key}
      assert key == key()

      assert [["estudio-norte", "Estudio Norte", "open", true, user]] =
               rows(
                 "SELECT id, name, origin, own_ai_key_required, opened_by FROM networks.networks"
               )

      assert user == user_id(email)

      assert [["ana-ruiz", "Ana Ruiz", true]] =
               rows("SELECT actor_id, name, admin FROM networks.memberships")

      # nothing written says the key: neither the admin log nor the events
      for table <- ~w(admin_log domain_events),
          do: refute(inspect(rows("SELECT t::text FROM networks.#{table} t")) =~ "wxyz")

      {:ok, step5, _} = live(conn, "/sign-up/mail/estudio-norte")
      assert has_element?(step5, ".cj-label", "Paso 5 de 5")

      {:ok, welcome, _} =
        step5 |> element("#not-now") |> render_click() |> follow_redirect(conn)

      assert render(welcome) =~ "Estudio Norte"

      {:ok, agent, _} = live(conn, "/n/estudio-norte/welcome/agent")
      html = agent |> element("#welcome-agent-form") |> render_submit(%{"name" => "Agente"})
      [token] = Regex.run(~r/ak_[a-z2-7]{8}_[\w-]+/, html)
      %{port: port} = McpHelpers.start_server()

      assert %{error?: false, body: %{"network" => _}} =
               McpHelpers.call(port, token, "estudio-norte", "whoami", %{})

      # and the instance sees where it comes from, never the key
      {instance, _} = log_in(build_conn(), ["instance_admin"])
      {:ok, admin, html} = live(instance, "/admin/networks")
      assert has_element?(admin, "#origin-estudio-norte")
      refute html =~ "wxyz"
    end

    test "OR3 a key that fails its test creates nothing and says why", %{conn: conn} do
      NetworkAiKeyHelpers.openrouter(NetworkAiKeyHelpers.refuse("/key", 402))
      html = conn |> signed_up() |> refused_network("Estudio Norte")
      assert html =~ "No se ha creado nada"
      refute html =~ key()
      assert rows("SELECT id FROM networks.networks") == []
      assert rows("SELECT actor_id FROM networks.memberships") == []
      assert rows("SELECT network_id FROM networks.ai_keys") == []
    end

    test "OR8 a taken address is said by its field, before asking for the key", %{conn: conn} do
      McpHelpers.create_network("ocupada")
      {:ok, view, _} = conn |> signed_up() |> live("/sign-up/network")
      html = view |> form("#sign-up-network", network: %{name: "Ocupada"}) |> render_submit()
      assert html =~ "ya está"
      refute has_element?(view, "#sign-up-key")
    end

    test "OR8 going back or changing the language keeps what was typed", %{conn: conn} do
      conn = signed_up(conn)
      {:ok, view, _} = live(conn, "/sign-up/network")
      view |> form("#sign-up-network", network: %{name: "Estudio Norte"}) |> render_submit()
      path = assert_patch(view)

      {:ok, again, _} = live(conn, path)
      assert has_element?(again, "#sign-up-key")
      again |> element("#sign-up-back") |> render_click()
      assert has_element?(again, ~s(#network-name[value="Estudio Norte"]))
    end

    test "OR8 who left half way finds step 3 on signing in, and is asked for their name", %{
      conn: conn
    } do
      signed_up(conn, email = email())
      login = %{"user" => %{"email" => email, "password" => password()}}
      conn = post(build_conn(), "/log-in", login)
      assert redirected_to(conn) == "/sign-up/network"

      {:ok, view, _} = conn |> recycle() |> live("/sign-up/network")
      assert has_element?(view, "#member-name")

      html =
        view
        |> form("#sign-up-network", network: %{name: "Estudio", member_name: " "})
        |> render_submit()

      assert html =~ "member-name-error"

      view
      |> form("#sign-up-network", network: %{name: "Estudio", member_name: "Ana Ruiz"})
      |> render_submit()

      assert has_element?(view, "#sign-up-key")
    end

    test "OR4 one each: the second is not offered until the first is deleted", %{conn: conn} do
      conn = signed_up(conn)
      network(conn, "Estudio Norte")
      assert {:error, {:redirect, %{to: "/networks"}}} = live(conn, "/sign-up/network")
      {:ok, view, _} = live(conn, "/networks?todas=1")
      refute has_element?(view, "#own-network")

      {:ok, _} =
        DeleteNetwork.run(%{
          actor: Actor.user("root", ["networks.network.delete"]),
          id: "estudio-norte"
        })

      assert to(conn) == "/sign-up/network"
    end

    test "OR8 who belongs to a network of somebody else may have one too", %{conn: conn} do
      McpHelpers.create_network("ajena")
      {conn, user} = log_in(conn)
      McpHelpers.add_member("ajena", user, "ana")
      assert to(conn) == "/networks"
      {:ok, view, _} = live(conn, "/networks?todas=1")
      assert has_element?(view, "#own-network a[href='/sign-up/network']")
    end

    test "OR5 AUTH21 a platform account is not offered it nor can create it", %{conn: conn} do
      McpHelpers.create_network("otra", [], onboarding: :done)
      {conn, _} = log_in(conn, ["instance_admin"])
      refute to(conn) == "/sign-up/network"
      assert {:error, {:redirect, %{to: "/networks"}}} = live(conn, "/sign-up/network")
    end
  end

  describe "its mail" do
    import NetworkMailHelpers, except: [restore_mail: 0]

    setup %{conn: conn} do
      NetworkMailHelpers.restore_mail()
      open_registration()
      conn = signed_up(conn)
      network(conn, "Estudio Norte")
      %{conn: conn}
    end

    defp mail(view) do
      view
      |> form("#mail-form",
        mail: %{provider: "resend", from: "Estudio <red@estudio.example>", secret_value: "re_x"}
      )
      |> render_submit()
    end

    test "OR9 one that passes the test is saved, and the network sends by it", %{conn: conn} do
      network_answers(200)
      {:ok, view, _} = live(conn, "/sign-up/mail/estudio-norte")
      mail(view)
      assert_redirect(view, "/n/estudio-norte/welcome", 5000)
      assert_received {:network_mail, %{"key" => "re_x"}}

      {:ok, welcome, _} = live(conn, "/n/estudio-norte/settings/email")
      assert has_element?(welcome, "#mail-state", "su propio correo")
      # with it there, the step has nothing to offer
      assert {:error, {:redirect, %{to: "/networks"}}} = live(conn, "/sign-up/mail/estudio-norte")
    end

    test "OR9 one that fails is not saved, and the network stays", %{conn: conn} do
      network_answers(401)
      {:ok, view, _} = live(conn, "/sign-up/mail/estudio-norte")
      mail(view)
      html = render_async(view, 5000)
      assert html =~ "No se ha guardado nada"
      refute html =~ "re_x"
      assert rows("SELECT id FROM networks.networks") == [["estudio-norte"]]
    end

    test "OR9 only who administers it gets there", %{conn: conn} do
      {other, _} = log_in(build_conn())
      path = "/sign-up/mail/estudio-norte"
      assert {:error, {:redirect, %{to: "/networks"}}} = live(other, path)
      assert {:ok, _, _} = live(conn, path)
    end
  end

  describe "the invitations of a day" do
    test "OR6 past them, the web and the MCP refuse with the reason", %{conn: conn} do
      open_registration(%{invitations_per_day: 1})
      email = email()
      conn = signed_up(conn, email)
      network(conn, "Estudio Norte")
      user = user_id(email)

      invite = fn n ->
        Tejente.Networks.Memberships.Application.CreateInvitation.run(%{
          actor: Actor.user(user, []),
          network: "estudio-norte",
          email: "p#{n}@example.com",
          actor_id: "p#{n}",
          kind: :person,
          roles: ["role:member"]
        })
      end

      assert {:ok, _} = invite.(1)
      assert {:error, error} = invite.(2)
      assert TejenteWeb.MemberErrors.describe(error, "p2") =~ "1 invitación al día"

      assert {"invitation_limit", text} = TejenteWeb.Mcp.AdminErrors.render(error)
      assert text =~ "24 hours"
    end
  end
end
