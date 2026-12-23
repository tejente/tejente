defmodule TejenteWeb.I18nLiveViewsTest do
  # I18N3: the screens a member uses every day, in English and in Spanish. A key text of each one in each
  # language, plurals, and dates and costs written as the language does. What users wrote (claims, titles
  # of work) is never translated.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Knowledge.Search.Application.Search
  alias Tejente.Knowledge.Shared.Infrastructure.EctoAiUsageLog
  alias Tejente.Knowledge.Work.Application.Create
  alias TejenteWeb.Format
  alias TejenteWeb.Test.{McpHelpers, WebHelpers}

  setup %{conn: conn} do
    previous = Application.get_env(:tejente_web, :default_locale)
    on_exit(fn -> Application.put_env(:tejente_web, :default_locale, previous) end)

    ctx = WebHelpers.network_with_members(conn, "estudio")
    {admin, boss} = log_in(build_conn())
    McpHelpers.add_member("estudio", boss, "boss", ["role:partner"], true)

    %{claim_id: claim} =
      WebHelpers.propose("estudio", "marta", "projects", "The site opens at 7:30.")

    {:ok, %{work_id: work}} =
      Create.run(WebHelpers.deps("estudio"), "marta", %{
        request_id: "w-i18n",
        area: "projects",
        title: "Review the roof plan",
        due_at: "2027-03-05T10:00:00Z"
      })

    Map.merge(ctx, %{admin: admin, claim: claim, work: work})
  end

  defp locale(code), do: Application.put_env(:tejente_web, :default_locale, code)

  defp page(conn, code, path) do
    locale(code)
    {:ok, _view, html} = live(conn, path)
    html
  end

  # the key text of a screen in each language, and nothing of the other one
  defp both(conn, path, en, es) do
    en_html = page(conn, "en", path)
    es_html = page(conn, "es", path)
    assert en_html =~ en
    assert es_html =~ es
    refute en_html =~ es
    refute es_html =~ en
  end

  describe "the screens of the network in both languages" do
    test "Explorar", %{conn: conn} do
      both(
        conn,
        "/n/estudio/explore",
        "Search what the network knows",
        "Busca lo que sabe la red"
      )
    end

    test "all the claims", %{conn: conn} do
      both(conn, "/n/estudio/claims", "What the network knows, claim by claim", "ficha a ficha")
    end

    test "one claim", %{conn: conn, claim: claim} do
      both(
        conn,
        "/n/estudio/claims/#{claim}",
        "How this claim is found",
        "Cómo se encuentra esta ficha"
      )
    end

    test "Decidir", %{conn: conn} do
      both(
        conn,
        "/n/estudio/decide",
        "What waits for your decision",
        "Lo que espera tu decisión"
      )
    end

    test "Actividad", %{conn: conn} do
      both(conn, "/n/estudio/activity", "What the agents have done", "Qué han hecho los agentes")
    end

    test "Aportar", %{conn: conn} do
      both(conn, "/n/estudio/contribute", "Upload a document", "Subir un documento")
    end

    test "Documentos", %{conn: conn} do
      both(
        conn,
        "/n/estudio/documents",
        "An agent deposits and shares them",
        "Los deposita y comparte un agente"
      )
    end

    test "the list of work", %{conn: conn} do
      both(conn, "/n/estudio/work", "It is not knowledge", "No es conocimiento")
    end

    test "one work", %{conn: conn, work: work} do
      both(conn, "/n/estudio/work/#{work}", "Acceptance criterion", "Criterio de aceptación")
    end

    test "Conectar", %{conn: conn} do
      both(conn, "/n/estudio/connect", "Connect your agent", "Conecta tu agente")
    end

    test "Skills", %{conn: conn} do
      both(conn, "/n/estudio/skills", "Skills of the network", "Skills de la red")
    end

    test "Entities", %{conn: conn} do
      both(
        conn,
        "/n/estudio/entities",
        "The clients, projects, systems, people and documents",
        "Los clientes, proyectos, sistemas, personas y documentos"
      )
    end

    test "Ajustes", %{conn: conn} do
      both(conn, "/settings", "Open sessions", "Sesiones abiertas")
    end

    test "the networks of the person", %{conn: conn} do
      both(conn, "/networks?todas=1", "Your networks", "Tus redes")
    end

    test "the editor of an area", %{admin: admin} do
      both(admin, "/n/estudio/admin/areas/projects", "How it is written", "Cómo se escribe")
    end

    test "the layout of a network screen", %{conn: conn} do
      both(conn, "/n/estudio/claims", "Go to the menu", "Ir al menú")
    end

    test "the edit form of a work", %{admin: admin, work: work} do
      both(admin, "/n/estudio/work/#{work}/edit", "Due (optional)", "Vence (opcional)")
    end
  end

  describe "what users wrote is not translated" do
    test "a claim and a work keep their own words in both languages", %{conn: conn, work: work} do
      for code <- ~w(en es) do
        assert page(conn, code, "/n/estudio/claims") =~ "The site opens at 7:30."
        assert page(conn, code, "/n/estudio/work/#{work}") =~ "Review the roof plan"
      end
    end
  end

  describe "plurals" do
    test "a count of claims is right in both languages", %{conn: conn} do
      WebHelpers.propose("estudio", "marta", "projects", "Anchors are stainless steel.")
      WebHelpers.propose("estudio", "marta", "projects", "Wool is 8 cm thick.")

      assert page(conn, "en", "/n/estudio/claims") =~ "3 claims"
      assert page(conn, "es", "/n/estudio/claims") =~ "3 fichas"
      assert page(conn, "en", "/n/estudio/claims?q=anchors") =~ ~r/>1 claim</
      assert page(conn, "es", "/n/estudio/claims?q=anchors") =~ ~r/>1 ficha</
    end

    test "a count of works is right in both languages", %{conn: conn} do
      assert page(conn, "en", "/n/estudio/work") =~ ~r/>1 work</
      assert page(conn, "es", "/n/estudio/work") =~ ~r/>1 trabajo</
    end
  end

  describe "dates and numbers follow the language" do
    test "the due date of a work", %{conn: conn, work: work} do
      assert page(conn, "en", "/n/estudio/work") =~ "Mar 5, 2027"
      assert page(conn, "es", "/n/estudio/work") =~ "5 mar 2027"
      assert page(conn, "en", "/n/estudio/work/#{work}") =~ "Mar 5, 2027"
      assert page(conn, "es", "/n/estudio/work/#{work}") =~ "5 mar 2027"
    end

    test "the history of a work has the time as the language writes it", %{conn: conn, work: work} do
      en = page(conn, "en", "/n/estudio/work/#{work}")
      es = page(conn, "es", "/n/estudio/work/#{work}")
      today = DateTime.utc_now()
      assert en =~ Format.date(today, "en")
      assert es =~ Format.date(today, "es")
      assert en =~ ~r/\d{1,2}:\d{2} (AM|PM)/
      refute es =~ ~r/\d{1,2}:\d{2} (AM|PM)/
    end

    test "the history of a claim", %{conn: conn, claim: claim} do
      today = DateTime.utc_now()
      assert page(conn, "en", "/n/estudio/claims/#{claim}") =~ Format.date(today, "en")
      assert page(conn, "es", "/n/estudio/claims/#{claim}") =~ Format.date(today, "es")
    end

    test "the cost of the agents of a person", %{conn: conn} do
      d = WebHelpers.deps("estudio")
      caller = %{actor: "ana", api_key_id: "key_x", api_key_name: "Claude"}
      mine = %{d | scope: %{d.scope | caller: caller}}
      {:ok, _} = Search.run(mine, "ana", %{question: "Anything?", areas: ["projects"]})

      :ok =
        EctoAiUsageLog.record(d.scope, %{
          at: DateTime.utc_now(),
          actor_id: "ana",
          kind: "chat",
          operation: "ask",
          model: "m",
          cost: Decimal.new("1234.5000"),
          cost_source: "provider",
          status: "ok"
        })

      en = page(conn, "en", "/n/estudio/activity")
      es = page(conn, "es", "/n/estudio/activity")
      assert en =~ "$1,234.5000"
      assert es =~ "1.234,5000 $"
    end
  end

  # the keys of the code are English: a screen in English never shows a Spanish word of the old copy
  test "a screen in English has no Spanish left", %{conn: conn, admin: admin, work: work} do
    pages = [
      {conn, "/n/estudio/explore"},
      {conn, "/n/estudio/claims"},
      {conn, "/n/estudio"},
      {conn, "/n/estudio/activity"},
      {conn, "/n/estudio/contribute"},
      {conn, "/n/estudio/documents"},
      {conn, "/n/estudio/work"},
      {conn, "/n/estudio/work/#{work}"},
      {conn, "/n/estudio/connect"},
      {conn, "/n/estudio/skills"},
      {conn, "/n/estudio/entities"},
      {conn, "/n/estudio/entities/new"},
      {conn, "/settings"},
      {admin, "/n/estudio/admin/areas/projects"}
    ]

    for {c, path} <- pages do
      text =
        c
        |> page("en", path)
        |> LazyHTML.from_fragment()
        |> LazyHTML.text()
        # the selector of language names each one in itself
        |> String.replace("Español", "")

      refute text =~ ~r/[áéíóúñ¿¡]/u,
             "#{path} shows Spanish: #{inspect(Regex.run(~r/.{20}[áéíóúñ¿¡].{20}/su, text))}"
    end
  end
end
