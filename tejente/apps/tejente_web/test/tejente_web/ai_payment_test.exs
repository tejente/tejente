defmodule TejenteWeb.AiPaymentTest do
  # OR16-OR18: the sign-up of an instance that pays the AI with a credit, wired as in production.
  use TejenteWeb.Test.ConnCase, async: false

  import TejenteWeb.Test.NetworkAiKeyHelpers, only: [instance_key: 0]
  import TejenteWeb.Test.OpenRegistrationHelpers

  alias Tejente.Knowledge.Shared.Infrastructure.{EctoAiUsageLog, OpenRouter}
  alias Tejente.Networks.Shared.Infrastructure.Repo
  alias TejenteWeb.{Composition, OpenRegistration}
  alias TejenteWeb.Test.McpHelpers

  @block "¿Quieres probar Tejente?"
  @credit %{ai_payment: :instance_credit}

  setup %{conn: conn} do
    %{conn: put_req_header(conn, "x-forwarded-for", McpHelpers.unique("ip"))}
  end

  defp rows(sql), do: Repo.query!(sql).rows

  defp signed_up(conn) do
    conn = account(conn, "#{McpHelpers.unique("ana")}@estudio.example")
    assert redirected_to(conn) == "/sign-up/network"
    recycle(conn)
  end

  defp create(view, name) do
    view |> form("#sign-up-network", network: %{name: name}) |> render_submit()
  end

  defp spent(usd) do
    month = Date.utc_today() |> Date.beginning_of_month()

    Tejente.Knowledge.Shared.Infrastructure.Repo.query!(
      "INSERT INTO knowledge.ai_credit_months (month, spent_usd, updated_at) VALUES ($1, $2, now())",
      [month, Decimal.new(usd)]
    )
  end

  defp nothing! do
    assert rows("SELECT id FROM networks.networks") == []
    assert rows("SELECT network_id FROM networks.network_ai_credits") == []
    assert rows("SELECT network_id FROM networks.ai_keys") == []
  end

  describe "with a credit" do
    setup do
      open_registration(@credit)
    end

    test "OR17 from the e-mail to the welcome with no key, and a search the instance pays", %{
      conn: conn
    } do
      Application.put_env(
        :tejente_knowledge,
        OpenRouter,
        Keyword.put(OpenRouter.config(), :usage_log, EctoAiUsageLog)
      )

      page = conn |> get("/sign-up") |> html_response(200)
      assert page =~ "Paso 1 de 4"
      assert page =~ "crédito de IA limitado"
      refute page =~ "clave de OpenRouter con saldo"
      refute page =~ "La clave de la IA"

      {code_page, _} = ask(conn, "#{McpHelpers.unique("eva")}@estudio.example")
      assert html_response(code_page, 200) =~ "Paso 2 de 4"

      conn = signed_up(conn)
      {:ok, view, html} = live(conn, "/sign-up/network")
      assert html =~ "Paso 3 de 4"
      refute html =~ "OpenRouter"
      assert has_element?(view, "#create-network", "Crear la red")

      create(view, "Estudio Norte")
      {path, _} = assert_redirect(view, 5000)
      assert path == "/sign-up/mail/estudio-norte"
      refute_received {:openrouter, "/key", _}

      assert [[true]] = rows("SELECT own_ai_key_required FROM networks.networks")

      assert [["estudio-norte", usd]] =
               rows("SELECT network_id, credit_usd FROM networks.network_ai_credits")

      assert Decimal.equal?(usd, "1.00")
      assert rows("SELECT network_id FROM networks.ai_keys") == []

      {:ok, mail, html} = live(conn, path)
      assert html =~ "Paso 4 de 4"

      {:ok, welcome, html} =
        mail |> element("#not-now") |> render_click() |> follow_redirect(conn)

      refute html =~ "Falta la clave"
      refute has_element?(welcome, "#ai-key-alert")

      {:ok, settings, _} = live(conn, "/n/estudio-norte/settings/ai")
      assert has_element?(settings, "#ai-state", "crédito de la instancia")
      refute has_element?(settings, "#ai-key-alert")

      {:ok, agent, _} = live(conn, "/n/estudio-norte/welcome/agent")
      html = agent |> element("#welcome-agent-form") |> render_submit(%{"name" => "Agente"})
      [token] = Regex.run(~r/ak_[a-z2-7]{8}_[\w-]+/, html)
      %{port: port} = McpHelpers.start_server()

      # the projection of the networks context learns of the network from its outbox, not drained here
      deps = Composition.scheduled_deps("estudio-norte")
      :ok = deps.network_status.record(deps.scope, :active)

      assert %{error?: false} =
               McpHelpers.call(port, token, "estudio-norte", "search", %{
                 "question" => "which wool?"
               })

      instance = instance_key()
      assert_received {:openrouter, "/embeddings", ^instance}

      assert [["instance", true] | _] =
               Tejente.Knowledge.Shared.Infrastructure.Repo.query!(
                 "SELECT key_source, ai_credit FROM knowledge.ai_usage_log WHERE network_id = 'estudio-norte'"
               ).rows
    end

    test "OR17 changed to the visitor's key meanwhile: the key step, and why", %{conn: conn} do
      {:ok, view, _} = conn |> signed_up() |> live("/sign-up/network")
      {:ok, _} = change(%{ai_payment: :visitor_key})

      create(view, "Estudio Norte")
      assert render_async(view, 5000) =~ "Paso 4 de 5"
      assert has_element?(view, "#sign-up-key")
      assert has_element?(view, "#key-required", "Ahora cada red paga su IA")
      nothing!()

      view |> form("#sign-up-key", ai: %{secret_value: key()}) |> render_submit()
      {path, _} = assert_redirect(view, 5000)
      assert path == "/sign-up/mail/estudio-norte"
      assert rows("SELECT network_id FROM networks.ai_keys") == [["estudio-norte"]]
      assert rows("SELECT network_id FROM networks.network_ai_credits") == []
    end

    test "OR18 with the cap reached nothing is offered and the last step creates nothing", %{
      conn: conn
    } do
      signed = signed_up(conn)
      {:ok, view, _} = live(signed, "/sign-up/network")
      spent("100.00")

      refute build_conn() |> get("/log-in") |> html_response(200) =~ @block
      answer = get(build_conn(), "/sign-up")
      assert redirected_to(answer) == "/"
      assert Phoenix.Flash.get(answer.assigns.flash, :error) =~ "no caben más redes"

      assert create(view, "Estudio Norte") =~ "no caben más redes"
      nothing!()
      assert {:error, {:redirect, %{to: "/networks"}}} = live(signed, "/sign-up/network")

      {:ok, _} = change(%{ai_monthly_cap_usd: 101})
      assert build_conn() |> get("/log-in") |> html_response(200) =~ @block
      {:ok, _, _} = live(signed, "/sign-up/network")
    end
  end

  test "OR18 with the key of the visitor the cap changes nothing" do
    open_registration()
    spent("100.00")
    assert build_conn() |> get("/log-in") |> html_response(200) =~ @block
    assert OpenRegistration.state() == :open
  end

  defmodule Broken do
    def month_spent(_scope, _month), do: raise("down")
  end

  test "OR18 a spend that cannot be read is said to be unavailable" do
    open_registration(@credit)
    previous = Application.fetch_env!(:tejente_knowledge, :ai_costs_repository)
    Application.put_env(:tejente_knowledge, :ai_costs_repository, Broken)
    on_exit(fn -> Application.put_env(:tejente_knowledge, :ai_costs_repository, previous) end)

    assert OpenRegistration.month_spent(~D[2026-12-01]) == :unavailable
    assert OpenRegistration.state() == :full
  end
end
