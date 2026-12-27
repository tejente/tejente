defmodule TejenteWeb.AiCreditLiveTest do
  # AIK7, AIK10, AIK11: a network with an AI credit on the screens, wired as in production.
  use TejenteWeb.Test.ConnCase, async: false

  import TejenteWeb.Test.NetworkAiKeyHelpers

  alias Tejente.Knowledge.Ingest.Application.RunImports
  alias Tejente.Knowledge.Shared.Application.Context
  alias Tejente.Knowledge.Shared.Domain.{AiStopped, DomainError}

  alias Tejente.Knowledge.Shared.Infrastructure.{
    EctoAiUsageLog,
    OpenRouter,
    OpenRouterLlm,
    Repo,
    TextReader
  }

  alias Tejente.Networks.Settings.Domain.AiCredit

  alias Tejente.Networks.Settings.Infrastructure.Persistence.EctoAiCreditRepository, as: Credits

  alias TejenteWeb.{Composition, Net}
  alias TejenteWeb.Test.McpHelpers

  setup %{conn: conn} do
    openrouter()

    Application.put_env(
      :tejente_knowledge,
      OpenRouter,
      Keyword.put(OpenRouter.config(), :usage_log, EctoAiUsageLog)
    )

    network = McpHelpers.create_network(McpHelpers.unique("red"))
    {admin_conn, admin} = log_in(conn)
    McpHelpers.add_member(network, admin, "ana", [], true)
    %{conn: admin_conn, admin: admin, network: network}
  end

  defp grant(network, usd \\ "1.00") do
    :ok =
      Credits.save(%AiCredit{
        network_id: network,
        credit_usd: Decimal.new(usd),
        granted_at: DateTime.utc_now()
      })

    # as it is born (AIK7): a version that does not know the credit stops its AI instead of paying it
    %{num_rows: 1} =
      Tejente.Networks.Shared.Infrastructure.Repo.query!(
        "UPDATE networks.networks SET own_ai_key_required = true WHERE id = $1",
        [network]
      )
  end

  # born from open registration, with the demand lifted by an earlier version
  defp open_origin(network) do
    Tejente.Networks.Shared.Infrastructure.Repo.query!(
      "UPDATE networks.networks SET origin = 'open', opened_by = 'u-x', own_ai_key_required = false WHERE id = $1",
      [network]
    )
  end

  # the projection of the networks context learns of the network from its outbox, not drained here
  defp deps(network) do
    d = Composition.scheduled_deps(network)
    :ok = d.network_status.record(d.scope, :active)
    d
  end

  defp embed(network), do: Context.embed!(deps(network), ["one"], :document)

  defp spend(network, usd) do
    openrouter(fn
      "/embeddings" ->
        {200, json} = good("/embeddings")
        {200, Map.put(json, :usage, %{cost: usd})}

      other ->
        good(other)
    end)

    Application.put_env(
      :tejente_knowledge,
      OpenRouter,
      Keyword.put(OpenRouter.config(), :usage_log, EctoAiUsageLog)
    )

    embed(network)
  end

  defp rows(network) do
    %{rows: rows} =
      Repo.query!(
        "SELECT key_source, ai_credit FROM knowledge.ai_usage_log WHERE network_id = $1",
        [network]
      )

    rows
  end

  test "AIK7 a network with a credit works with no key and no screen says that one is missing", %{
    conn: conn,
    network: network
  } do
    grant(network)
    instance = instance_key()
    assert [_] = embed(network)
    assert_received {:openrouter, "/embeddings", ^instance}
    assert rows(network) == [["instance", true]]

    {:ok, menu, _} = live(conn, "/n/#{network}")
    refute has_element?(menu, "#ai-key-alert")
    {:ok, grid, _} = live(conn, "/n/#{network}/settings")
    refute has_element?(grid, "#tile-ai.cj-tile-warn")

    {:ok, view, html} = live(conn, "/n/#{network}/settings/ai")
    assert has_element?(view, "#ai-state", "crédito de la instancia")
    refute has_element?(view, "#ai-required")
    refute has_element?(view, "#ai-key-alert")
    refute html =~ "Falta la clave"

    {instance_admin, _} = log_in(build_conn(), ["instance_admin"])
    {:ok, admin_view, _} = live(instance_admin, "/admin/networks")
    assert has_element?(admin_view, "#ai-key-#{network}", "crédito de la instancia")
    refute has_element?(admin_view, "#ai-key-#{network}", "Configuración pendiente")
  end

  test "AIK7 a network of open origin without credit needs a key, and its demand has no buttons",
       %{
         conn: conn,
         network: network
       } do
    open_origin(network)

    error = assert_raise DomainError, fn -> embed(network) end
    assert error.code == :network_ai_key_missing
    refute_received {:openrouter, _, _}

    {:ok, menu, _} = live(conn, "/n/#{network}")
    assert has_element?(menu, "#ai-key-alert")

    {instance_admin, _} = log_in(build_conn(), ["instance_admin"])
    {:ok, view, _} = live(instance_admin, "/admin/networks")
    assert has_element?(view, "#ai-key-#{network}", "Configuración pendiente")
    refute has_element?(view, "#require-key-#{network}")
    refute has_element?(view, "#free-key-#{network}")

    # an event sent by hand is refused by the use case
    html = render_click(view, "free_key", %{"id" => network})
    assert html =~ "creada por registro"
  end

  test "AIK10 the errors of the web carry no amount, in English and Spanish", %{network: network} do
    grant(network, "0.50")
    spend(network, 0.75)
    error = assert_raise DomainError, fn -> embed(network) end
    assert error.code == :ai_credit_exhausted

    for code <- [:ai_credit_exhausted, :instance_ai_credit_exhausted, :ai_credit_unavailable] do
      english = Gettext.with_locale(TejenteWeb.Gettext, "en", fn -> message(code) end)
      spanish = Gettext.with_locale(TejenteWeb.Gettext, "es", fn -> message(code) end)
      assert english != spanish

      for text <- [english, spanish] do
        refute text =~ ~r/\d|\$|USD/
      end

      if code != :ai_credit_unavailable do
        assert english =~ "Settings, AI"
        assert spanish =~ "Configuraciones, IA"
      end
    end
  end

  test "AIK10 MCP tells why a search was refused, with no amount", %{network: network} do
    grant(network, "0.50")
    spend(network, 0.75)
    %{port: port} = McpHelpers.start_server()
    token = McpHelpers.member(network, "eva")
    deps(network)

    assert %{error?: true, body: %{"error" => %{"code" => code, "message" => message}}} =
             McpHelpers.call(port, token, network, "search", %{"question" => "which wool?"})

    assert code == "ai_credit_exhausted"
    assert message == AiStopped.error(:ai_credit_exhausted).message
    refute message =~ ~r/\d|\$|USD/
  end

  test "AIK11 an import that waits says why in the language of its reader", %{
    conn: conn,
    network: network
  } do
    McpHelpers.use_disk_vault()
    wire(reader: TextReader, llm: OpenRouterLlm)
    grant(network, "0.50")
    spend(network, 0.75)
    deps(network)

    {:ok, view, _} = live(conn, "/n/#{network}/contribute")
    view |> element("#tab-upload") |> render_click()

    doc =
      file_input(view, "#upload-form", :doc, [
        %{name: "acta.md", content: "# Acta\nWool 8 cm.", type: "text/markdown"}
      ])

    render_upload(doc, "acta.md")
    view |> form("#upload-form", upload: %{area: "projects"}) |> render_submit()

    assert {:ok, %{pending: [_], failed: []}} = RunImports.run(deps(network))

    {:ok, view, _} = live(conn, "/n/#{network}/contribute")
    html = view |> element("#tab-upload") |> render_click()
    assert html =~ "acta.md"
    assert html =~ "El crédito de IA de esta red se ha agotado"
  end

  defp wire(adapters) do
    previous = Application.get_env(:tejente_web, Composition, [])
    Application.put_env(:tejente_web, Composition, Keyword.merge(previous, adapters))
    on_exit(fn -> Application.put_env(:tejente_web, Composition, previous) end)
  end

  defp message(code), do: Net.message(AiStopped.error(code))
end
