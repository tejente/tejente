defmodule TejenteWeb.Onboarding.JourneyTest do
  # ON10–ON18: the whole onboarding of the instance, in each language.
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
      create: "Create the account and enter the network"
    },
    "es" => %{
      ready: "Todo listo para empezar",
      network: "Crea tu primera red",
      who: "¿Quién administrará Estudio Norte?",
      create: "Crear cuenta y entrar en la red"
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
      conn = conn |> recycle() |> get("/n/estudio-norte")
      assert html_response(conn, 200) =~ ~s(lang="#{unquote(locale)}")
    end
  end
end
