defmodule TejenteWeb.Onboarding.JourneyTest do
  # ON10–ON19: the whole onboarding of the instance, in each language, into the one of the network.
  use TejenteWeb.Test.ConnCase, async: false

  alias TejenteWeb.Test.SetupFakes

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
            "terms" => "true"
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
end
