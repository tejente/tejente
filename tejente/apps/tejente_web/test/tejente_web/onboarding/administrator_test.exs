defmodule TejenteWeb.Onboarding.AdministratorTest do
  # ON14–ON18: the first administrator of the network, and the end of the onboarding.
  use TejenteWeb.Test.ConnCase, async: false

  import ExUnit.CaptureLog

  alias Tejente.Accounts.Users.Application.{FindUserIdByEmail, LogIn}
  alias Tejente.Networks.Memberships.Application.ListMyNetworks
  alias Tejente.Shared.Actor
  alias TejenteWeb.Test.{EmailCode, McpHelpers}

  @password "correct horse battery"
  @new "ana@tuempresa.com"

  defmodule FailingMail do
    @behaviour TejenteWeb.Mail
    @impl true
    def deliver(_message, _config), do: {:error, :mail_failed}
  end

  # makes `AcceptInvitation` refuse the account that has just been created
  defmodule EveryoneIsPlatform do
    def platform?(_user_id), do: true
  end

  setup %{conn: conn} do
    mail = Application.get_env(:tejente_web, TejenteWeb.Mail)
    deps = Application.get_env(:tejente_networks, Tejente.Networks.Networks)

    on_exit(fn ->
      put_mail(mail)
      Application.put_env(:tejente_networks, Tejente.Networks.Networks, deps)
    end)

    put_mail(adapter: TejenteWeb.Test.MailCapture, public_url: "https://tejente.example.com")

    McpHelpers.create_network("estudio")
    {conn, user} = log_in(conn, ["instance_admin"])
    %{conn: conn, user: user}
  end

  defp put_mail(nil), do: Application.delete_env(:tejente_web, TejenteWeb.Mail)
  defp put_mail(value), do: Application.put_env(:tejente_web, TejenteWeb.Mail, value)

  defp mine(params \\ %{}),
    do: %{
      "who" => "me",
      "admin" =>
        Map.merge(
          %{
            "name" => "Ana Ruiz",
            "email" => @new,
            "password" => @password,
            "terms" => "true",
            "legal_shown" => TejenteWeb.Test.LegalHelpers.shown()
          },
          params
        )
    }

  defp theirs(params \\ %{}),
    do: %{
      "who" => "other",
      "admin" => Map.merge(%{"name" => "Marta Gil", "email" => "marta@tuempresa.com"}, params)
    }

  # ON37: with mail configured "Me" carries the code sent to its e-mail
  defp submit(conn, params),
    do: post(conn, "/setup/administrator", EmailCode.confirmed(conn, params))

  defp user_id(email) do
    case FindUserIdByEmail.run(%{actor: Actor.system(), email: email}) do
      {:ok, id} -> id
      _ -> nil
    end
  end

  defp members,
    do:
      Tejente.Networks.Shared.Infrastructure.Repo.query!(
        "SELECT actor_id, name, roles, admin FROM networks.memberships ORDER BY actor_id"
      ).rows

  defp invitations,
    do:
      Tejente.Networks.Shared.Infrastructure.Repo.query!(
        "SELECT email, actor_id, roles, admin, status FROM networks.invitations ORDER BY email"
      ).rows

  defp untouched(user) do
    assert members() == []
    refute Enum.any?(invitations(), &(List.last(&1) == "pending"))
    assert user_id(@new) == nil
    assert {:ok, _} = LogIn.run(%{email: user.email, password: user.password})
  end

  test "ON14 step 3 offers both ways", %{conn: conn, user: user} do
    # with mail "Me" asks for the e-mail first (ON37, email_confirmation_test)
    put_mail(adapter: TejenteWeb.Mail.None)
    {:ok, view, html} = live(conn, "/setup")

    assert html =~ "¿Quién administrará estudio?"
    assert html =~ user.email
    assert has_element?(view, ~s(#setup-own[action="/setup/administrator"]))
    assert has_element?(view, ~s(#setup-other[action="/setup/administrator"]))
    assert has_element?(view, "#who-me[checked]")
    assert has_element?(view, ~s(#setup-own a[href="/legal/terms"]))
    assert has_element?(view, ~s(#onboarding-account a#setup-sign-out[href="/log-out"]))
  end

  # the test configuration logs only warnings: at :debug the parameters and the queries are written too
  defp debug_log(fun) do
    level = Logger.level()
    Logger.configure(level: :debug)

    try do
      with_log(fun)
    after
      Logger.configure(level: level)
    end
  end

  test "ON15 Me: the new account is the only member and administrator, and the browser is it",
       %{conn: conn, user: user} do
    {conn, log} = debug_log(fn -> submit(conn, mine()) end)
    assert redirected_to(conn) == "/n/estudio"
    # the request was logged, its password filtered
    assert log =~ "[FILTERED]"
    refute log =~ @password

    assert members() == [["ana-ruiz", "Ana Ruiz", ["role:admin"], true]]
    id = user_id(@new)
    assert {:ok, [%{id: "estudio"}]} = ListMyNetworks.run(id)

    token = get_session(conn, "user_token")
    assert token != user.token
    assert {:ok, _view, _html} = conn |> recycle() |> live("/n/estudio")

    # the instance session is revoked on the server, not only replaced in the browser
    old = Plug.Test.init_test_session(build_conn(), %{"user_token" => user.token})
    assert {:error, {:redirect, %{to: "/log-in"}}} = live(old, "/admin/networks")
  end

  test "ON15 the new account keeps the language of the page", %{conn: conn} do
    conn = submit(conn, mine()) |> recycle()
    {:ok, actor} = actor_of(conn)

    assert {:ok, "es"} =
             Tejente.Accounts.Users.Application.FindLocale.run(%{actor: actor})
  end

  defp actor_of(conn) do
    conn = get(conn, "/n/estudio")

    Tejente.Accounts.Users.Application.FindActorBySessionToken.run(%{
      token: get_session(conn, "user_token")
    })
  end

  for {case_name, params, field} <- [
        {"a blank name", %{"name" => " "}, "name"},
        {"an e-mail as name", %{"name" => "ana@x.com"}, "name"},
        {"a broken e-mail", %{"email" => "ana"}, "email"},
        {"a weak password", %{"password" => "short"}, "password"},
        {"unaccepted terms", %{"terms" => "false"}, "terms"}
      ] do
    test "ON15 refuses #{case_name} and leaves nothing", %{conn: conn, user: user} do
      conn = submit(conn, mine(unquote(Macro.escape(params))))
      html = html_response(conn, 422)

      assert html =~ ~s(id="own-#{unquote(field)}-error")
      refute html =~ @password
      untouched(user)
    end
  end

  test "LT11 LT13 the first administrator keeps what it was shown", %{conn: conn} do
    TejenteWeb.Test.OpenRegistrationHelpers.publish()
    shown = TejenteWeb.Test.LegalHelpers.shown()

    assert conn |> submit(mine(%{"legal_shown" => shown})) |> redirected_to() == "/n/estudio"
    assert %{number: 1, locale: "es"} = TejenteWeb.Test.LegalHelpers.accepted(@new)
  end

  test "ON15 refuses an e-mail that already has an account", %{conn: conn} do
    other = create_user()
    conn = submit(conn, mine(%{"email" => String.upcase(other.email)}))

    assert html_response(conn, 422) =~ "ya tiene una cuenta"
    assert members() == []
    assert invitations() == []
  end

  test "ON15 ON18 fields that are not text are refused like empty ones", %{conn: conn, user: user} do
    crafted = %{"name" => ["a"], "email" => %{"a" => "b"}, "password" => %{"a" => "b"}}

    for params <- [mine(crafted), theirs(crafted), mine(%{"terms" => %{"a" => "b"}})] do
      assert conn |> submit(params) |> html_response(422)
    end

    untouched(user)
  end

  test "ON15 the password hint is tied to its field, and the limit is told in characters",
       %{conn: conn} do
    html = conn |> submit(mine(%{"password" => String.duplicate("ñ", 37)})) |> html_response(422)

    assert html =~ ~s(aria-describedby="own-password-error own-password-hint")
    assert html =~ "entre 12 y 72 caracteres" or html =~ "between 12 and 72 characters"
    refute html =~ "bytes"
    assert html =~ "data-submit-once"
  end

  test "ON17 refuses the instance e-mail and any platform account, in both ways",
       %{conn: conn, user: user} do
    operator = create_user(["operator"])

    for email <- ["  " <> String.upcase(user.email) <> " ", operator.email],
        params <- [mine(%{"email" => email}), theirs(%{"email" => email})] do
      conn = submit(conn, params)
      assert html_response(conn, 422) =~ "permisos sobre toda la instancia"
      assert members() == []
      assert invitations() == []
    end
  end

  test "ON15 an account that could not join is explained, and the step can be repeated",
       %{conn: conn} do
    deps = Application.get_env(:tejente_networks, Tejente.Networks.Networks)

    Application.put_env(
      :tejente_networks,
      Tejente.Networks.Networks,
      Keyword.put(deps, :platform_accounts, EveryoneIsPlatform)
    )

    html = conn |> submit(mine()) |> html_response(422)

    assert html =~ "se ha creado, pero no ha podido entrar en la red"
    assert html =~ "Otra persona"
    assert members() == []
    assert [[@new, "ana-ruiz", ["role:admin"], true, "revoked"]] = invitations()

    Application.put_env(:tejente_networks, Tejente.Networks.Networks, deps)
    conn = submit(conn, theirs(%{"email" => @new, "name" => "Ana Ruiz"}))
    assert html_response(conn, 200) =~ "ya tiene quien la administre"
  end

  test "ON15 signing in paused for the address: the administrator exists and is sent to sign in",
       %{conn: conn, user: user} do
    # the count of wrong passwords outlives the test: an address of its own
    email = McpHelpers.unique("paused") <> "@tuempresa.com"
    for _ <- 1..8, do: LogIn.run(%{email: email, password: "wrong password here"})

    conn = submit(conn, mine(%{"email" => email}))

    assert redirected_to(conn) == "/log-in"
    assert get_session(conn, "user_token") == nil
    assert [["ana-ruiz", _, _, true]] = members()
    old = Plug.Test.init_test_session(build_conn(), %{"user_token" => user.token})
    assert {:error, {:redirect, %{to: "/log-in"}}} = live(old, "/admin/networks")
  end

  test "ON18 Someone else: an administrator invitation sent by e-mail, with no link", %{
    conn: conn
  } do
    conn = submit(conn, theirs())
    html = html_response(conn, 200)

    assert html =~ "Instalación terminada"
    assert html =~ "estudio ya tiene quien la administre"
    assert html =~ "Hemos enviado la invitación a marta@tuempresa.com"
    refute html =~ "/invitations/"
    assert html =~ ~s(href="/admin")
    refute html =~ "language-picker"
    assert html =~ "setup-sign-out"

    assert_received {:mail, %{to: "marta@tuempresa.com"}}
    assert [["marta@tuempresa.com", "marta-gil", ["role:admin"], true, "pending"]] = invitations()
    assert get_resp_header(conn, "cache-control") == ["no-store"]
  end

  test "ON18 AUTH22 without mail the link is shown once", %{conn: conn} do
    put_mail(adapter: TejenteWeb.Mail.None, public_url: "https://tejente.example.com")

    {conn, log} = debug_log(fn -> submit(conn, theirs()) end)
    html = html_response(conn, 200)
    assert log =~ "/setup/administrator"
    assert html =~ "El correo no está configurado"

    assert [_, link] =
             Regex.run(~r{(https://tejente\.example\.com/invitations/inv_[^<\s]+)}, html)

    refute log =~ link
    refute log =~ link |> String.split("/") |> List.last()
    refute inspect(get_session(conn)) =~ "inv_"

    token = link |> String.split("/") |> List.last()
    assert {:ok, _} = Tejente.Networks.Memberships.Application.FindInvitation.run(token)

    # a reload sends the form again: the onboarding is over
    conn = submit(recycle(conn), theirs())
    assert redirected_to(conn) == "/admin"
    assert length(invitations()) == 1
  end

  test "ON18 AUTH22 when sending fails with mail configured, the link is not shown", %{
    conn: conn
  } do
    put_mail(adapter: FailingMail, public_url: "https://tejente.example.com")

    conn = submit(conn, theirs())
    html = html_response(conn, 200)

    assert html =~ "No se ha podido enviar el correo"
    refute html =~ "/invitations/"
    refute html =~ "inv_"
    assert html =~ "retira la invitación"
    assert html =~ ~s(href="/admin")
    assert [["marta@tuempresa.com", "marta-gil", ["role:admin"], true, "pending"]] = invitations()
  end

  for {name, id} <- [{"Instance Admin", "instance-admin-2"}, {"System", "system-2"}] do
    test "ON15 AUTH22 the name #{name} does not give an id the log keeps for others", %{
      conn: conn
    } do
      assert conn |> submit(theirs(%{"name" => unquote(name)})) |> html_response(200)
      assert [[_, unquote(id), _, true, "pending"]] = invitations()
    end
  end

  test "ON18 an e-mail with an ordinary account can be invited", %{conn: conn} do
    other = create_user()

    assert conn |> submit(theirs(%{"email" => other.email})) |> html_response(200)
    assert length(invitations()) == 1
  end

  test "ON16 the endpoint is refused to other accounts" do
    conn = submit(build_conn(), mine())
    assert redirected_to(conn) == "/log-in"

    for roles <- [[], ["operator"]] do
      {conn, _} = log_in(build_conn(), roles)

      for params <- [mine(), theirs()] do
        assert conn |> submit(params) |> redirected_to() == "/"
      end
    end

    assert members() == []
    assert invitations() == []
    assert user_id(@new) == nil
  end

  test "ON16 refused once the network has an open invitation or a member", %{conn: conn} do
    assert conn |> submit(theirs()) |> html_response(200)

    for params <- [mine(), theirs(%{"email" => "eva@tuempresa.com", "name" => "Eva"})] do
      assert conn |> submit(params) |> redirected_to() == "/admin"
    end

    assert length(invitations()) == 1
    assert user_id(@new) == nil

    Tejente.Networks.Shared.Infrastructure.Repo.query!("DELETE FROM networks.invitations")
    McpHelpers.add_member("estudio", create_user(), "eva")

    assert conn |> submit(mine()) |> redirected_to() == "/admin"
    assert length(members()) == 1
    assert user_id(@new) == nil
  end

  test "ON16 a request that makes no sense is turned back", %{conn: conn, user: user} do
    conn = submit(conn, %{"who" => "me", "admin" => "x"})
    assert redirected_to(conn) == "/setup"
    untouched(user)
  end
end
