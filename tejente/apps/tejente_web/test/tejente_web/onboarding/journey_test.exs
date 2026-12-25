defmodule TejenteWeb.Onboarding.JourneyTest do
  # ON10–ON36: the whole onboarding of the instance, in each language, into the one of the network.
  use TejenteWeb.Test.ConnCase, async: false

  alias TejenteWeb.Test.{EmailCode, McpHelpers, SetupFakes}

  setup do
    SetupFakes.use!()
    :ok
  end

  @texts %{
    "en" => %{
      ready: "All set to start",
      network: "Create your first network",
      who: "Who will administer Estudio Norte?",
      create: "Create the account and enter the network",
      welcome: "You are in. Who else?"
    },
    "es" => %{
      ready: "Todo listo para empezar",
      network: "Crea tu primera red",
      who: "¿Quién administrará Estudio Norte?",
      create: "Crear cuenta y entrar en la red",
      welcome: "Ya estás dentro. ¿Quién más?"
    }
  }

  for locale <- ["en", "es"] do
    test "ON15 sign in, checks, network, administrator and inside the network (#{locale})" do
      texts = @texts[unquote(locale)]
      instance = create_user(["instance_admin"])

      conn =
        build_conn()
        |> post("/language", %{"locale" => unquote(locale), "return_to" => "/log-in"})
        |> recycle()
        |> post("/log-in", %{
          "user" => %{"email" => instance.email, "password" => instance.password}
        })

      assert redirected_to(conn) == "/setup"
      conn = recycle(conn)

      {:ok, view, _html} = live(conn, "/setup")
      assert render_async(view, 30_000) =~ texts.ready
      assert view |> element("#setup-continue") |> render_click() =~ texts.network

      html =
        view
        |> element("#setup-network")
        |> render_submit(%{
          "network" => %{"name" => "Estudio Norte", "address" => "estudio-norte"}
        })

      assert html =~ texts.who
      assert html =~ texts.create

      conn =
        post(conn, "/setup/administrator", %{
          "who" => "me",
          "admin" => %{
            "name" => "Ana Ruiz",
            "email" => "ana@tuempresa.com",
            "password" => "correct horse battery",
            "terms" => "true",
            "legal_shown" => TejenteWeb.Test.LegalHelpers.shown()
          }
        })

      assert redirected_to(conn) == "/n/estudio-norte"
      # the new network receives its administrator in its own onboarding
      conn = conn |> recycle() |> get("/n/estudio-norte")
      assert redirected_to(conn) == "/n/estudio-norte/welcome"

      conn = conn |> recycle() |> get("/n/estudio-norte/welcome")
      page = html_response(conn, 200)
      assert page =~ ~s(lang="#{unquote(locale)}")
      assert page =~ texts.welcome
    end
  end

  # ON37: the same with mail configured, where the e-mail is confirmed before the account exists
  test "ON15 ON37 with mail: the checks send their mail and the code opens the network" do
    mail = Application.get_env(:tejente_web, TejenteWeb.Mail)

    on_exit(fn ->
      if mail,
        do: Application.put_env(:tejente_web, TejenteWeb.Mail, mail),
        else: Application.delete_env(:tejente_web, TejenteWeb.Mail)
    end)

    Application.put_env(:tejente_web, TejenteWeb.Mail,
      adapter: TejenteWeb.Test.MailCapture,
      public_url: "https://tejente.example.com",
      notify: self()
    )

    instance = create_user(["instance_admin"])

    conn =
      build_conn()
      |> post("/log-in", %{
        "user" => %{"email" => instance.email, "password" => instance.password}
      })
      |> recycle()

    {:ok, view, _} = live(conn, "/setup")
    render_async(view, 30_000)
    email = instance.email
    assert_received {:mail, %{to: ^email}}
    view |> element("#setup-continue") |> render_click()

    view
    |> element("#setup-network")
    |> render_submit(%{"network" => %{"name" => "Estudio Norte", "address" => "estudio-norte"}})

    params = %{
      "who" => "me",
      "admin" => %{
        "name" => "Ana Ruiz",
        "email" => "ana@tuempresa.com",
        "password" => "correct horse battery",
        "terms" => "true",
        "legal_shown" => TejenteWeb.Test.LegalHelpers.shown()
      }
    }

    conn = post(conn, "/setup/administrator", EmailCode.confirmed(conn, params))

    assert redirected_to(conn) == "/n/estudio-norte"
    conn = conn |> recycle() |> get("/n/estudio-norte")
    assert redirected_to(conn) == "/n/estudio-norte/welcome"
  end

  # ON28: from the first sign-in of the administrator to the network, with an agent connected for real
  test "ON36 invite, continue, create the key, call with it, see it connected and enter" do
    %{port: port} = McpHelpers.start_server()
    instance = create_user(["instance_admin"])

    conn =
      build_conn()
      |> post("/log-in", %{
        "user" => %{"email" => instance.email, "password" => instance.password}
      })
      |> recycle()

    {:ok, view, _} = live(conn, "/setup")
    render_async(view, 30_000)
    view |> element("#setup-continue") |> render_click()

    view
    |> element("#setup-network")
    |> render_submit(%{"network" => %{"name" => "Estudio Norte", "address" => "estudio-norte"}})

    conn =
      conn
      |> post("/setup/administrator", %{
        "who" => "me",
        "admin" => %{
          "name" => "Ana Ruiz",
          "email" => "ana@tuempresa.com",
          "password" => "correct horse battery",
          "terms" => "true",
          "legal_shown" => TejenteWeb.Test.LegalHelpers.shown()
        }
      })
      |> recycle()

    {:ok, welcome, _} = live(conn, "/n/estudio-norte/welcome")

    welcome
    |> element("#welcome-invite")
    |> render_submit(%{"emails" => "marta@tuempresa.com"})

    for pid <- Task.Supervisor.children(TejenteWeb.MailTasks) do
      ref = Process.monitor(pid)
      assert_receive {:DOWN, ^ref, :process, ^pid, _}, 5_000
    end

    assert {:error, {:live_redirect, %{to: "/n/estudio-norte/welcome/agent" = step_2}}} =
             welcome |> element("#welcome-continue") |> render_click()

    {:ok, agent, _} = live(conn, step_2)

    html =
      agent |> element("#welcome-agent-form") |> render_submit(%{"name" => "Agente de Ana"})

    [token] = Regex.run(~r/ak_[a-z2-7]{8}_[\w-]+/, html)

    assert %{error?: false, body: me} =
             McpHelpers.call(port, token, "estudio-norte", "whoami", %{})

    assert inspect(me) =~ "ana"

    send(agent.pid, :poll)
    assert has_element?(agent, "#agent-connected", "Agente de Ana")
    assert has_element?(agent, "#agent-facts", "Ana Ruiz")

    assert {:error, {:live_redirect, %{to: "/n/estudio-norte"}}} =
             agent |> element("#agent-enter") |> render_click()

    assert {:ok, _, _} = live(conn, "/n/estudio-norte")

    for path <- ~w(welcome welcome/agent) do
      assert {:error, {:live_redirect, %{to: "/n/estudio-norte"}}} =
               live(conn, "/n/estudio-norte/#{path}")
    end
  end
end
