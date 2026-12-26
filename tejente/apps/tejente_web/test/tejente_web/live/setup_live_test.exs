defmodule TejenteWeb.SetupLiveTest do
  # ON5–ON9: the system check of the onboarding.
  use TejenteWeb.Test.ConnCase, async: false

  import ExUnit.CaptureLog

  alias Tejente.Knowledge.Shared.Infrastructure.{OpenRouter, OpenRouterProbe}
  alias TejenteWeb.Composition
  alias TejenteWeb.Test.{McpHelpers, SetupFakes}

  @continue "#setup-continue"

  setup %{conn: conn} do
    SetupFakes.use!()
    mail = Application.get_env(:tejente_web, TejenteWeb.Mail)
    on_exit(fn -> put_mail(mail) end)
    put_mail(adapter: TejenteWeb.Test.MailCapture, notify: self(), public_url: "http://localhost")

    {conn, user} = log_in(conn, ["instance_admin"])
    %{conn: conn, user: user}
  end

  defp put_mail(nil), do: Application.delete_env(:tejente_web, TejenteWeb.Mail)
  defp put_mail(value), do: Application.put_env(:tejente_web, TejenteWeb.Mail, value)

  defp setup_page(conn, answers \\ []) do
    SetupFakes.set(answers)
    {:ok, view, _html} = live(conn, "/setup")
    render_async(view, 30_000)
    view
  end

  defp row(view, id), do: view |> element("#check-#{id}") |> render()

  defp status(view, id) do
    [_, status] = Regex.run(~r/data-status="([a-z]+)"/, row(view, id))
    status
  end

  defp disabled?(view), do: has_element?(view, "button#{@continue}[disabled]")

  # the commands of a row, in order
  defp offered(view, id) do
    view
    |> row(id)
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("code")
    |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim()))
  end

  # what `tejente config set` refuses, read from the command itself
  defp refused_by_tejente do
    script = File.read!(Path.expand("../../../../../deploy/tejente", __DIR__))

    Enum.flat_map(~w(COMPOSE_OWNED PROTECTED), fn list ->
      [_, names] = Regex.run(~r/^#{list}="([^"]*)"/m, script)
      names |> String.replace("\\\n", " ") |> String.split()
    end)
  end

  test "ON5 every check has a row, and warnings do not block", %{conn: conn, user: user} do
    view = setup_page(conn)

    assert Enum.map(~w(database vault ai mail url), &status(view, &1)) ==
             ~w(ok ok ok ok warning)

    refute disabled?(view)
    assert render(view) =~ user.email
    assert render(view) =~ "Todo listo para empezar"
    assert row(view, "database") =~ "Conectada y con la última versión."
    assert row(view, "database") =~ "✓ Correcto"
  end

  test "ON9 the side panel names the three steps with their state", %{conn: conn} do
    view = setup_page(conn)
    panel = view |> element("#onboarding-steps") |> render()

    for text <- [
          "Ahora",
          "Comprobar el sistema",
          "Pendiente",
          "Crear la primera red",
          "Nombrar a su administrador"
        ],
        do: assert(panel =~ text)

    assert has_element?(view, "#onboarding-steps [aria-current=step]", "Comprobar el sistema")
    assert render(view) =~ "Cuenta de instancia"
    assert render(view) =~ "Crea y gestiona redes. No entra en ellas."
  end

  test "ON9 the instance account signs out from the panel of every step", %{conn: conn} do
    view = setup_page(conn)
    sign_out = ~s(#onboarding-account a#setup-sign-out[href="/log-out"][data-method="delete"])
    assert has_element?(view, sign_out, "Salir")

    view |> element(@continue) |> render_click()
    assert has_element?(view, "#setup-network")
    assert has_element?(view, sign_out, "Salir")

    conn = delete(conn, "/log-out")
    assert {:error, {:redirect, %{to: "/log-in"}}} = conn |> recycle() |> live("/setup")
  end

  test "ON5 the database check reads the real databases and their migrations" do
    assert Tejente.EventBus.Admin.database() == :ok

    Tejente.Networks.Shared.Infrastructure.Repo.query!(
      "DELETE FROM networks_schema_migrations WHERE version = " <>
        "(SELECT max(version) FROM networks_schema_migrations)"
    )

    assert Tejente.EventBus.Admin.database() == :pending_migrations
  end

  test "ON5 while checking each row says so and Continue is refused", %{conn: conn} do
    SetupFakes.set(hold: self())
    {:ok, view, _html} = live(conn, "/setup")
    assert_receive {:checking, probe}, 20_000

    assert status(view, "vault") == "checking"
    assert row(view, "vault") =~ "Comprobando"
    assert disabled?(view)
    assert render_click(view, "continue") =~ "setup-continue"

    send(probe, :go)
    SetupFakes.set([])
    render_async(view, 30_000)
    refute disabled?(view)
  end

  for {answers, id, commands} <- [
        {[database: :unreachable], "database", ["sudo tejente status"]},
        {[database: :pending_migrations], "database", ["sudo tejente restart"]},
        {[vault: :cannot_write], "vault", ["sudo tejente logs"]},
        {[vault: :other_content], "vault", ["sudo tejente logs"]},
        {[llm: :rejected_key], "ai", ["sudo tejente config set OPENROUTER_API_KEY"]},
        {[embedding: :rejected_key], "ai", ["sudo tejente config set OPENROUTER_API_KEY"]},
        {[llm: :no_credit], "ai", ["sudo tejente config set OPENROUTER_API_KEY"]},
        {[llm: :unknown_model], "ai", ["sudo tejente config set TEJENTE_LLM_MODEL"]},
        {[llm: :timeout, embedding: :rejected_key], "ai",
         ["sudo tejente config set OPENROUTER_API_KEY"]}
      ] do
    test "ON6 #{inspect(answers)} blocks and says what to do", %{conn: conn} do
      view = setup_page(conn, unquote(answers))
      # a changed setting needs the start that reads it
      commands =
        case unquote(commands) do
          ["sudo tejente config set" <> _ | _] = set -> set ++ ["sudo tejente restart"]
          other -> other
        end

      assert status(view, unquote(id)) == "blocked"
      assert row(view, unquote(id)) =~ "! Error"
      assert offered(view, unquote(id)) == commands
      assert disabled?(view)
      assert render(view) =~ "Falta arreglar una cosa"

      # also when the event is sent by hand
      render_click(view, "continue")
      refute_redirected(view, "/admin")
    end
  end

  test "ON6 a row with several commands says to run them one at a time", %{conn: conn} do
    put_mail(adapter: TejenteWeb.Mail.None)
    view = setup_page(conn, database: :pending_migrations)

    assert row(view, "mail") =~ "de una en una"
    refute row(view, "database") =~ "de una en una"
  end

  test "ON40 what gives commands also says what to do without the install script", %{conn: conn} do
    put_mail(adapter: TejenteWeb.Mail.None)
    view = setup_page(conn, database: :pending_migrations)

    assert view |> element("#other-ways") |> render() =~ ".env"
    assert has_element?(view, "#other-ways a[href*='ENVIRONMENT.md']")
  end

  test "ON6 the disk vault says what can be wrong and names its variable, with no command for it",
       %{conn: conn} do
    row = conn |> setup_page(vault: :cannot_write) |> row("vault")

    for text <- ["disco", "permiso para escribir", "TEJENTE_VAULT_DIR"],
        do: assert(row =~ text)
  end

  test "ON6 what failed in the vault is written in the log, where the page sends the person",
       %{conn: conn} do
    assert capture_log(fn -> setup_page(conn, vault: :cannot_write) end) =~
             "the document store failed the system check (write_failed): "
  end

  test "ON6 no failure offers to set what the installed command refuses", %{conn: conn} do
    refused = refused_by_tejente()
    assert "DATABASE_URL" in refused and "TEJENTE_VAULT_DIR" in refused
    put_mail(adapter: TejenteWeb.Mail.None)

    failing =
      [
        [database: :unreachable],
        [database: :pending_migrations],
        [vault: :cannot_write],
        [vault: :other_content]
      ] ++
        for(
          model <- [:llm, :embedding],
          reason <- [:rejected_key, :no_credit, :unknown_model, :wrong_dimensions, :timeout],
          do: [{model, reason}]
        )

    s3 = Tejente.Knowledge.Shared.Infrastructure.S3Vault
    composition = Application.get_env(:tejente_web, Composition)

    views =
      for(answers <- failing, do: setup_page(conn, answers)) ++
        [
          (
            Application.put_env(:tejente_web, Composition, Keyword.put(composition, :vault, s3))
            setup_page(conn)
          )
        ]

    for view <- views, id <- ~w(database vault ai mail url) do
      for "sudo tejente config set " <> name <- offered(view, id),
          do: refute(name in refused, "#{id} offers to set #{name}")
    end
  end

  for reason <- [:unknown_model, :wrong_dimensions] do
    test "ON6 embedding #{reason} blocks without offering to set the model", %{conn: conn} do
      view = setup_page(conn, embedding: unquote(reason))
      row = row(view, "ai")

      assert status(view, "ai") == "blocked"
      assert row =~ "TEJENTE_EMBEDDING_MODEL"
      assert row =~ "de 64 dimensiones"
      assert row =~ "en la configuración del servidor"
      refute row =~ "tejente config set"
      assert disabled?(view)
    end
  end

  test "ON6 wrong dimensions name the variable that fixes the size", %{conn: conn} do
    view = setup_page(conn, embedding: :wrong_dimensions)
    assert row(view, "ai") =~ "TEJENTE_EMBEDDING_DIMENSIONS"
  end

  test "ON5 two blockers are counted", %{conn: conn} do
    view = setup_page(conn, database: :unreachable, llm: :no_credit)
    assert render(view) =~ "Faltan 2 cosas por arreglar"
  end

  test "ON6 a check that dies refuses Continue and can be repeated", %{conn: conn} do
    view = setup_page(conn, database: :kill)

    assert render(view) =~ "No se ha podido comprobar el sistema"
    assert disabled?(view)
    render_click(view, "continue")
    refute_redirected(view, "/admin")

    SetupFakes.set([])
    view |> element("#setup-recheck") |> render_click()
    render_async(view, 30_000)
    refute disabled?(view)
  end

  test "ON6 pages opened during a check share it instead of paying another", %{conn: conn} do
    SetupFakes.set(hold: self())
    {:ok, first, _html} = live(conn, "/setup")
    assert_receive {:checking, probe}, 20_000
    {:ok, second, _html} = live(conn, "/setup")
    # the second page has asked by now
    Process.sleep(300)

    send(probe, :go)
    # a second run would now have the lock and stop here too
    refute_receive {:checking, _}, 10_000
    render_async(first, 30_000)
    render_async(second, 30_000)

    refute_received {:checking, _}
    assert status(second, "vault") == "ok"
    refute disabled?(second)
  end

  test "ON5 a bucket that fails names the bucket and its credentials", %{conn: conn} do
    s3 = Tejente.Knowledge.Shared.Infrastructure.S3Vault
    composition = Application.get_env(:tejente_web, Composition)
    Application.put_env(:tejente_web, Composition, Keyword.put(composition, :vault, s3))

    view = setup_page(conn)

    for name <- ~w(ENDPOINT BUCKET REGION ACCESS_KEY SECRET_KEY) do
      assert row(view, "vault") =~ "TEJENTE_S3_#{name}"
    end
  end

  test "ON6 the mail warning names every variable a start would ask for", %{conn: conn} do
    put_mail(adapter: TejenteWeb.Mail.None)
    view = setup_page(conn)
    both = ~w(TEJENTE_MAIL_FROM TEJENTE_PUBLIC_URL)

    # one block of commands for each way, never both in one sequence
    for {way, title, own, other} <- [
          {"resend", "Con Resend", "RESEND_API_KEY", "TEJENTE_SMTP_HOST"},
          {"smtp", "Con tu propio servidor SMTP", "TEJENTE_SMTP_HOST", "RESEND_API_KEY"}
        ] do
      block = view |> element("#check-mail-#{way}") |> render()
      assert block =~ title

      for name <- [own | both], do: assert(block =~ "sudo tejente config set #{name}")

      refute block =~ other
      assert Enum.count(Regex.scan(~r/sudo tejente restart/, block)) == 1
    end

    put_mail(
      adapter: TejenteWeb.Mail.None,
      public_url: "https://tejente.example.com",
      from: "a@example.com"
    )

    row = conn |> setup_page() |> row("mail")
    assert row =~ "sudo tejente config set RESEND_API_KEY"
    refute row =~ "TEJENTE_MAIL_FROM"
    refute row =~ "TEJENTE_PUBLIC_URL"
  end

  for reason <- [:timeout, :rate_limited, :provider_error, :unreachable, :failed] do
    test "ON6 #{reason} of the AI only warns", %{conn: conn} do
      view = setup_page(conn, llm: unquote(reason))

      assert status(view, "ai") == "warning"
      assert row(view, "ai") =~ "! Aviso"
      refute disabled?(view)
    end
  end

  test "ON6 no mail and no HTTPS warn", %{conn: conn} do
    put_mail(adapter: TejenteWeb.Mail.None)
    view = setup_page(conn)

    assert status(view, "mail") == "warning"
    assert row(view, "mail") =~ "Claude y ChatGPT lo necesitan para conectarse."
    assert row(view, "mail") =~ "sudo tejente config set RESEND_API_KEY"
    assert status(view, "url") == "warning"
    assert row(view, "url") =~ "sudo tejente config set TEJENTE_PUBLIC_URL"
    refute disabled?(view)
  end

  test "ON5 an https public address is correct", %{conn: conn} do
    original = Application.get_env(:tejente_web, TejenteWeb.Endpoint)
    change = &TejenteWeb.Endpoint.config_change([{TejenteWeb.Endpoint, &1}], [])
    on_exit(fn -> change.(original) end)

    change.(Keyword.put(original, :url, scheme: "https", host: "tejente.example.com", port: 443))

    view = setup_page(conn)

    assert status(view, "url") == "ok"
    assert row(view, "url") =~ "https://tejente.example.com, con conexión segura."
    assert status(view, "mail") == "ok"
    assert row(view, "mail") =~ "Se ha enviado un correo de prueba a"
  end

  test "ON7 Check again repeats the checks, and Continue leads to the first network", %{
    conn: conn
  } do
    view = setup_page(conn, llm: :rejected_key)
    assert disabled?(view)

    SetupFakes.set([])
    view |> element("#setup-recheck") |> render_click()
    render_async(view, 30_000)
    assert status(view, "ai") == "ok"

    view |> element(@continue) |> render_click()
    assert has_element?(view, "#setup-network")
  end

  test "ON3 a network set up meanwhile ends the onboarding", %{conn: conn} do
    view = setup_page(conn)
    McpHelpers.create_network("estudio")
    McpHelpers.add_member("estudio", create_user(), "ana")

    view |> element("#setup-recheck") |> render_click()
    assert_redirect(view, "/setup")
    assert {:error, {:live_redirect, %{to: "/admin"}}} = live(conn, "/setup")
  end

  test "ON8 neither the page nor the log holds the key", %{conn: conn} do
    key = "sk-or-v1-secret-of-the-page"
    previous = Application.get_env(:tejente_knowledge, OpenRouter)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:tejente_knowledge, OpenRouter, previous),
        else: Application.delete_env(:tejente_knowledge, OpenRouter)
    end)

    Application.put_env(:tejente_knowledge, OpenRouter,
      api_key: key,
      llm_model: "a/chat",
      embedding_model: "a/embed",
      post: fn _, _, _ ->
        {:ok, 401, JSON.encode!(%{error: %{message: "bad key #{key}"}})}
      end
    )

    composition = Application.get_env(:tejente_web, Composition)

    Application.put_env(
      :tejente_web,
      Composition,
      Keyword.put(composition, :ai_probe, OpenRouterProbe)
    )

    log =
      capture_log(fn ->
        view = setup_page(conn)
        assert status(view, "ai") == "blocked"
        refute render(view) =~ key
      end)

    refute log =~ key
  end

  test "ON1 the page offers the language and returns to itself", %{conn: conn} do
    view = setup_page(conn)

    assert has_element?(view, ~s(#language-picker input[name="return_to"][value="/setup"]))

    conn = post(conn, "/language", %{"locale" => "en", "return_to" => "/setup"})
    assert redirected_to(conn) == "/setup"

    {:ok, view, _html} = conn |> recycle() |> live("/setup")
    assert render_async(view, 30_000) =~ "All set to start"
  end
end
