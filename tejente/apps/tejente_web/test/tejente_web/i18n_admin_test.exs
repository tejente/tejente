defmodule TejenteWeb.I18nAdminTest do
  # I18N4: the administration screens in English and in Spanish: a key text of each one in each language,
  # dates and numbers written as the language does, and the CSV that stays English whatever the language.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.{EctoAiUsageLog, Repo}
  alias Tejente.Networks.Memberships.Application.CreateInvitation
  alias TejenteWeb.Format
  alias TejenteWeb.Test.{McpHelpers, ReportClock}

  setup %{conn: conn} do
    previous = Application.get_env(:tejente_web, :default_locale)
    on_exit(fn -> Application.put_env(:tejente_web, :default_locale, previous) end)

    ReportClock.freeze()
    Repo.query!("TRUNCATE knowledge.ai_usage_log, knowledge.ai_budgets RESTART IDENTITY")

    McpHelpers.create_network("estudio", [
      %{"id" => "projects", "owner" => "role:partner", "policy" => %{"level" => "open"}}
    ])

    {admin, ana} = log_in(conn)
    McpHelpers.add_member("estudio", ana, "ana", ["role:partner"], true)
    {instance, _} = log_in(build_conn(), ["instance_admin"])

    spend("12.30", "extract-claims/3", "ana")
    spend("1234.50", "embedding:query", "luis")

    %{admin: admin, instance: instance, ana: ana}
  end

  defp spend(cost, operation, actor) do
    :ok =
      EctoAiUsageLog.record(Scope.new("estudio"), %{
        at: DateTime.add(ReportClock.utc_now(), -2, :hour),
        kind: "chat",
        operation: operation,
        model: "anthropic/claude-haiku-5.5",
        prompt_tokens: 100,
        completion_tokens: 20,
        total_tokens: 120,
        cached_tokens: 0,
        cost: Decimal.new(cost),
        cost_source: "provider",
        status: "ok",
        actor_id: actor
      })
  end

  defp page(conn, code, path) do
    Application.put_env(:tejente_web, :default_locale, code)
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

  describe "the screens of the admin hub in both languages" do
    test "Areas", %{admin: admin} do
      both(admin, "/n/estudio/admin", "Areas of the network", "Áreas de la red")
    end

    test "Members", %{admin: admin} do
      both(admin, "/n/estudio/admin?tab=members", "Privacy and notices", "Privacidad y avisos")
    end

    test "Roles", %{admin: admin} do
      both(admin, "/n/estudio/admin?tab=roles", "Roles of the network", "Roles de la red")
    end

    test "Agents", %{admin: admin} do
      both(
        admin,
        "/n/estudio/admin?tab=agents",
        "There are no agent keys or connections in this network yet.",
        "Todavía no hay claves ni conexiones de agentes en esta red."
      )
    end

    test "Costs", %{admin: admin} do
      both(admin, "/n/estudio/admin?tab=costs", "Spend per day", "Gasto por día")
    end

    test "the tabs and the title of the hub", %{admin: admin} do
      en = page(admin, "en", "/n/estudio/admin")
      es = page(admin, "es", "/n/estudio/admin")
      assert en =~ "Administer estudio"
      assert es =~ "Administrar estudio"
      assert en =~ "Network settings"
      assert es =~ "Ajustes de la red"
      assert has_text?(en, "#tab-costs", "Costs")
      assert has_text?(es, "#tab-costs", "Costes")
    end
  end

  describe "the other screens of administration in both languages" do
    test "settings of the network", %{admin: admin} do
      both(
        admin,
        "/n/estudio/settings/network",
        "What applies to the whole network",
        "Lo que vale para toda la red"
      )
    end

    test "the settings grid and the mail of the network", %{admin: admin} do
      both(
        admin,
        "/n/estudio/settings",
        "The mail the network sends with",
        "El correo con el que envía la red"
      )

      both(admin, "/n/estudio/settings/email", "Test and save", "Probar y guardar")
      both(admin, "/n/estudio/settings/ai", "The key of this network", "La clave de esta red")
    end

    test "one member", %{admin: admin} do
      both(admin, "/n/estudio/admin/members/ana", "Remove from the network", "Quitar de la red")
    end

    test "one role", %{admin: admin} do
      both(admin, "/n/estudio/roles/partner", "Areas it answers for", "Áreas de las que responde")
    end

    test "the networks of the instance", %{instance: instance} do
      both(instance, "/admin/networks", "Create a network", "Crear una red")
    end

    test "the AI costs of the instance", %{instance: instance} do
      both(
        instance,
        "/admin/ai-costs",
        "AI costs of the instance",
        "Costes de IA de la instancia"
      )
    end
  end

  # the keys of the code are English: an administration screen in English never shows Spanish
  test "an administration screen in English has no Spanish left", %{
    admin: admin,
    instance: instance
  } do
    pages =
      for tab <- ~w(areas members roles agents costs), do: {admin, "/n/estudio/admin?tab=#{tab}"}

    pages =
      pages ++
        [
          {admin, "/n/estudio/settings"},
          {admin, "/n/estudio/settings/network"},
          {admin, "/n/estudio/settings/email"},
          {admin, "/n/estudio/settings/ai"},
          {admin, "/n/estudio/admin/members/ana"},
          {admin, "/n/estudio/roles/partner"},
          {admin, "/n/estudio/admin/areas/projects"},
          {instance, "/admin/networks"},
          {instance, "/admin/ai-costs"}
        ]

    for {conn, path} <- pages do
      text =
        conn
        |> page("en", path)
        |> LazyHTML.from_fragment()
        |> LazyHTML.text()
        # the selector of language names each one in itself
        |> String.replace("Español", "")

      refute text =~ ~r/[áéíóúñ¿¡]/u,
             "#{path} shows Spanish: #{inspect(Regex.run(~r/.{20}[áéíóúñ¿¡].{20}/su, text))}"
    end
  end

  describe "dates and numbers follow the language" do
    test "the costs of the instance: money, thousands and the range of days", %{
      instance: instance
    } do
      en = page(instance, "en", "/admin/ai-costs")
      es = page(instance, "es", "/admin/ai-costs")

      assert en =~ "$1,246.80"
      assert es =~ "1.246,80 $"
      refute en =~ "1.246,80"
      refute es =~ "1,246.80"

      assert en =~ "December 1–15, 2026"
      assert es =~ "1–15 de diciembre de 2026"

      assert en =~ "2 calls"
      assert es =~ "2 llamadas"
    end

    test "the costs of a network for its admin", %{admin: admin} do
      en = page(admin, "en", "/n/estudio/admin?tab=costs")
      es = page(admin, "es", "/n/estudio/admin?tab=costs")

      assert en =~ "$1,246.80"
      assert es =~ "1.246,80 $"
      assert en =~ "December 1–15, 2026"
      assert es =~ "1–15 de diciembre de 2026"
    end

    test "the expiry of an invitation in the members tab", %{admin: admin, ana: ana} do
      {:ok, %{invitation: invitation}} =
        CreateInvitation.run(%{
          actor: Tejente.Shared.Actor.user(ana.id, []),
          network: "estudio",
          email: "nueva@example.com",
          actor_id: "nueva",
          kind: :person,
          roles: [],
          admin: false
        })

      en = page(admin, "en", "/n/estudio/admin?tab=members")
      es = page(admin, "es", "/n/estudio/admin?tab=members")
      assert en =~ Format.date(invitation.expires_at, "en")
      assert es =~ Format.date(invitation.expires_at, "es")
      refute en =~ Format.date(invitation.expires_at, "es")
    end

    test "the count of members of a network in the list of the instance", %{instance: instance} do
      assert page(instance, "en", "/admin/networks") =~ ~r/\b1 member\b/
      assert page(instance, "es", "/admin/networks") =~ ~r/\b1 miembro\b/
    end

    test "the money is written by language", %{} do
      Gettext.put_locale(TejenteWeb.Gettext, "en")
      assert TejenteWeb.Costs.money(1234.5) == "$1,234.50"
      assert TejenteWeb.Costs.percent(0.46) == "46%"
      Gettext.put_locale(TejenteWeb.Gettext, "es")
      assert TejenteWeb.Costs.money(1234.5) == "1.234,50 $"
      assert TejenteWeb.Costs.percent(0.46) == "46 %"
    end
  end

  test "the agents of a network: kinds, never used and the date of creation", %{
    admin: admin,
    ana: ana
  } do
    {:ok, created} =
      Tejente.Accounts.ApiKeys.Application.CreateApiKey.run(%{
        id: Ecto.UUID.generate(),
        name: "Claude de Ana",
        permissions: ["knowledge.claim.read"],
        network: "estudio",
        full: false,
        actor: ana.actor
      })

    en = page(admin, "en", "/n/estudio/admin?tab=agents")
    es = page(admin, "es", "/n/estudio/admin?tab=agents")

    assert en =~ "Claude de Ana"
    assert en =~ "Never"
    assert es =~ "Nunca"
    assert en =~ "Revoke…"
    assert es =~ "Revocar…"
    assert en =~ Format.date(DateTime.utc_now(), "en")
    assert es =~ Format.date(DateTime.utc_now(), "es")
    refute is_nil(created)
  end

  describe "the CSV of the costs is an exchange format" do
    test "its headers and words are English in any language", %{instance: instance} do
      for code <- ["en", "es"] do
        Application.put_env(:tejente_web, :default_locale, code)
        conn = get(instance, "/admin/ai-costs.csv?range=month")
        [header | rows] = conn |> response(200) |> String.split("\n", trim: true)

        assert header ==
                 "network,name,spend,calls,prompt_tokens,completion_tokens,average_cost,monthly_budget,spent_month,budget_status,own_key_spend"

        assert Enum.any?(rows, &String.starts_with?(&1, "estudio,estudio,"))
        assert Enum.any?(rows, &(&1 =~ ~r/,no_budget,[\d.]+$/))
      end
    end
  end

  defp has_text?(html, selector, text) do
    html |> LazyHTML.from_fragment() |> LazyHTML.query(selector) |> LazyHTML.text() =~ text
  end
end
