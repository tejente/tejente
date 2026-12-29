defmodule TejenteWeb.DocumentsLiveTest do
  # CU17, CU12: the documents screen (mock-up Documentos) and the e-mail that leads to it.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Knowledge.Documents.Application.Deposit
  alias Tejente.Knowledge.Subscriptions.Application.DeliverNotices
  alias Tejente.Networks.Settings.Application.SharingSettings
  alias TejenteWeb.{Composition, Mail}
  alias TejenteWeb.Test.McpHelpers

  setup %{conn: conn} do
    McpHelpers.use_disk_vault()

    McpHelpers.create_network("estudio", [
      %{"id" => "projects", "owner" => "role:partner", "policy" => %{"level" => "open"}}
    ])

    {ana_conn, ana} = log_in(conn)
    McpHelpers.add_member("estudio", ana, "ana", ["role:partner"], true)
    {luis_conn, luis} = log_in(build_conn())
    McpHelpers.add_member("estudio", luis, "luis", [])

    previous = Application.get_env(:tejente_web, Mail)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:tejente_web, Mail, previous),
        else: Application.delete_env(:tejente_web, Mail)
    end)

    %{ana: ana_conn, luis: luis_conn, ana_user: ana}
  end

  defp deposit(extra) do
    deps = Composition.scheduled_deps("estudio")

    cmd =
      Map.merge(
        %{
          request_id: "r-#{System.unique_integer([:positive])}",
          area: "projects",
          title: "Plan de obra",
          text: "# Plan"
        },
        extra
      )

    {:ok, result} = Deposit.run(deps, "ana", cmd, %{key: "muse"})
    {deps, result}
  end

  defp file(name, type), do: %{content: "bytes of #{name}", name: name, media_type: type}

  defp deposit_file(title, name, type, extra \\ %{}),
    do: deposit(Map.merge(%{title: title, text: nil, file: file(name, type)}, extra))

  # The titles of the rows, in the order they are drawn.
  defp titles(html),
    do:
      ~r/class="cj-doc-title">([^<]+)</
      |> Regex.scan(html, capture: :all_but_first)
      |> List.flatten()

  describe "the list (FD1..FD4)" do
    test "FD1 pages of 20 with the total, and what the member cannot see is not counted", %{
      ana: ana,
      luis: luis
    } do
      for i <- 1..21, do: deposit(%{title: "Documento #{i}", text: "texto #{i}"})
      deposit(%{title: "Reservado", text: "reservado", share_with: ["ana"]})

      {:ok, view, html} = live(luis, "/n/estudio/documents")
      assert has_element?(view, "#documents-count", "21 documentos")
      assert html =~ "Mostrando 20 de 21"
      refute html =~ "Reservado"

      view |> element("#documents-more") |> render_click()
      assert render(view) =~ "Mostrando 21 de 21"
      refute has_element?(view, "#documents-more")

      {:ok, view, _} = live(ana, "/n/estudio/documents")
      assert has_element?(view, "#documents-count", "22 documentos")
    end

    test "FD2 keywords, type and scope are chips in the address that can be removed", %{
      luis: luis
    } do
      deposit_file("Balance anual", "balance.pdf", "application/pdf")
      deposit_file("Balance de caja", "caja.xlsx", "application/vnd.ms-excel")
      deposit_file("Plan", "plan.pdf", "application/pdf", %{share_with: ["luis"]})

      {:ok, view, _} = live(luis, "/n/estudio/documents")
      assert has_element?(view, "#documents-count", "3 documentos")

      # only the types that are there, with how many
      assert has_element?(view, ~s(#f-tipo option[value="application/pdf"]))
      assert has_element?(view, ~s(#f-tipo option[value="application/vnd.ms-excel"]))
      refute has_element?(view, ~s(#f-tipo option[value="image/png"]))

      view
      |> form("#documents-filters", f: %{q: "balance", tipo: "application/pdf"})
      |> render_change()

      assert_patch(view, "/n/estudio/documents?q=balance&tipo=application%2Fpdf")
      assert has_element?(view, "#documents-count", "1 documento")
      assert has_element?(view, "#documents-count a[aria-label='Quitar el filtro «balance»']")
      assert has_element?(view, "#documents-count a[aria-label='Quitar el filtro PDF']")

      view
      |> element("#documents-count a[aria-label='Quitar el filtro «balance»']")
      |> render_click()

      assert_patch(view, "/n/estudio/documents?tipo=application%2Fpdf")
      assert has_element?(view, "#documents-count", "2 documentos")

      view |> element("#documents-count a", "Quitar filtros") |> render_click()
      assert has_element?(view, "#documents-count", "3 documentos")

      view |> form("#documents-filters", f: %{mostrar: "sin_abrir"}) |> render_change()
      assert has_element?(view, "#documents-count", "1 documento")
      assert render(view) =~ "Plan"

      view |> form("#documents-filters", f: %{mostrar: "mis_agentes"}) |> render_change()
      assert has_element?(view, "#documents-count", "0 documentos")
      assert render(view) =~ "Ningún documento coincide"
    end

    test "CU37 the search box finds a document by its description and says so in Spanish and English",
         %{luis: luis} do
      deposit(%{title: "Factura", text: "f", description: "Canalones de cinc"})
      deposit(%{title: "Plano", text: "p"})

      for {locale, placeholder} <- [
            {"es", "Busca por título, archivo, descripción o etiqueta"},
            {"en", "Search by title, file, description or tag"}
          ] do
        conn = Plug.Conn.put_req_header(luis, "accept-language", locale)
        {:ok, view, html} = live(conn, "/n/estudio/documents?q=cinc+canalon")
        assert titles(html) == ["Factura"]
        assert has_element?(view, ~s(#f-q[placeholder="#{placeholder}"]))
      end

      # a box of signs filters nothing
      {:ok, _view, html} = live(luis, "/n/estudio/documents?q=%21%21")
      assert Enum.sort(titles(html)) == ["Factura", "Plano"]
    end

    test "FD2 the area is a select of the member's areas", %{luis: luis} do
      {:ok, view, _} = live(luis, "/n/estudio/documents")
      assert has_element?(view, ~s(#f-area option[value="projects"]))
    end

    test "FD3 the three orders", %{luis: luis} do
      deposit(%{title: "Zeta", text: "z", retain_until: ~U[2030-01-01 00:00:00Z]})
      deposit(%{title: "Árbol", text: "a"})
      deposit(%{title: "Medio", text: "m", retain_until: ~U[2027-01-01 00:00:00Z]})

      {:ok, _view, html} = live(luis, "/n/estudio/documents")
      assert titles(html) |> Enum.sort() == ["Medio", "Zeta", "Árbol"]

      {:ok, _view, html} = live(luis, "/n/estudio/documents?orden=titulo")
      assert titles(html) == ["Árbol", "Medio", "Zeta"]

      {:ok, _view, html} = live(luis, "/n/estudio/documents?orden=retencion")
      assert titles(html) == ["Medio", "Zeta", "Árbol"]

      {:ok, view, _} = live(luis, "/n/estudio/documents")
      view |> form("#documents-filters", f: %{orden: "titulo"}) |> render_change()
      assert_patch(view, "/n/estudio/documents?orden=titulo")
    end

    test "FD4 a row opens in place with its versions and downloads, one at a time", %{
      ana: ana,
      luis: luis
    } do
      {_, %{document_id: one}} = deposit(%{title: "Uno", text: "uno v1", tags: ["obra"]})
      deposit(%{document_id: one, text: "uno v2", title: nil})
      {_, %{document_id: two}} = deposit(%{title: "Dos", text: "dos"})

      {:ok, view, _} = live(luis, "/n/estudio/documents")
      refute has_element?(view, "#row-#{one} .cj-list-detail")

      view |> element("#row-#{one} button.cj-list-summary") |> render_click()
      assert has_element?(view, "#row-#{one} .cj-list-detail", "v2")
      assert has_element?(view, "#row-#{one} .cj-list-detail", "v1")
      assert has_element?(view, "#row-#{one} .cj-list-detail", "obra")
      assert has_element?(view, "#row-#{one} .cj-list-detail", "Nadie lo ha descargado")

      assert has_element?(
               view,
               ~s(#row-#{one} a[href="/n/estudio/documents/#{one}"]),
               "Abrir documento"
             )

      refute has_element?(view, "#row-#{one} #ask-retire")

      view |> element("#row-#{two} button.cj-list-summary") |> render_click()
      refute has_element?(view, "#row-#{one} .cj-list-detail")
      assert has_element?(view, "#row-#{two} .cj-list-detail")

      # downloading is recorded and the row says so the next time it opens
      assert {:error, {:redirect, %{to: url}}} =
               view |> element("#download-#{two}") |> render_click()

      assert get(build_conn(), URI.parse(url).path).resp_body == "dos"

      {:ok, again, _} = live(luis, "/n/estudio/documents")
      again |> element("#row-#{two} button.cj-list-summary") |> render_click()
      assert has_element?(again, "#row-#{two} .cj-list-detail", "1 vez")

      # retiring is still in the page of the document, not in the list
      {:ok, ana_view, _} = live(ana, "/n/estudio/documents")
      ana_view |> element("#row-#{two} button.cj-list-summary") |> render_click()
      refute has_element?(ana_view, "#ask-retire")
    end
  end

  test "CU17 who it is shared with sees it, downloads it and cannot retire it", %{
    luis: luis,
    ana: ana
  } do
    {_, %{document_id: id}} = deposit(%{share_with: ["luis"]})

    {:ok, view, html} = live(luis, "/n/estudio/documents")
    assert html =~ "Plan de obra"
    assert html =~ "sin abrir"
    assert has_element?(view, "#net-section", "Documentos")
    {:ok, menu, _html} = live(luis, "/n/estudio")
    assert has_element?(menu, "#tile-documents .cj-count", "1")

    view |> element("#row-#{id} button.cj-list-summary") |> render_click()

    assert {:error, {:redirect, %{to: url}}} =
             view |> element("#download-#{id}") |> render_click()

    assert get(build_conn(), URI.parse(url).path).resp_body == "# Plan"

    {:ok, _view, html} = live(luis, "/n/estudio/documents/#{id}")
    assert html =~ "son datos"
    refute html =~ "ask-retire"

    {:ok, view, _html} = live(ana, "/n/estudio/documents/#{id}")
    view |> element("#ask-retire") |> render_click()
    view |> form("#retire-form", retire: %{confirm: "retirar"}) |> render_submit()

    {:ok, _view, html} = live(luis, "/n/estudio/documents/#{id}")
    assert html =~ "No encuentras ese documento"
  end

  test "CU30 a link shows as plain text: no anchor on its address and no download button", %{
    luis: luis
  } do
    url = "https://example.com/board/7?x=1&y=2"

    {_, %{document_id: id}} =
      deposit(%{
        title: "Tablero",
        text: nil,
        url: url,
        description: "Seguimiento de la obra",
        share_with: ["luis"]
      })

    {:ok, view, html} = live(luis, "/n/estudio/documents")
    assert html =~ "Tablero"
    assert html =~ "https://example.com/board/7?x=1&amp;y=2"
    assert html =~ "enlace"

    view |> element("#row-#{id} button.cj-list-summary") |> render_click()
    assert has_element?(view, "#row-#{id} .cj-list-detail", "Seguimiento de la obra")
    refute has_element?(view, "#download-#{id}")
    assert has_element?(view, ~s(#row-#{id} a[href="/n/estudio/documents/#{id}"]))
    refute render(view) =~ ~s(href="https://example.com)

    {:ok, view, html} = live(luis, "/n/estudio/documents/#{id}")
    assert html =~ "https://example.com/board/7?x=1&amp;y=2"
    assert html =~ "Seguimiento de la obra"
    refute has_element?(view, "#download")
    refute html =~ ~s(href="https://example.com)
    refute html =~ "Descargar"

    # a forged download event does nothing for a link
    render_hook(view, "download", %{"id" => id})
    assert has_element?(view, "h1", "Tablero")
  end

  test "CU12 the recipient gets an e-mail only when the network turns notices on", %{
    ana_user: ana_user
  } do
    test = self()

    Application.put_env(:tejente_web, Mail,
      adapter: Mail.Resend,
      api_key: "re_k",
      from: "Red <red@estudio.es>",
      public_url: "https://red.estudio.es",
      post: fn _url, _headers, body ->
        send(test, {:mail, JSON.decode!(body)})
        {:ok, 200, "{}"}
      end
    )

    {deps, _} = deposit(%{share_with: ["luis"]})
    {:ok, _} = DeliverNotices.run(deps)
    refute_received {:mail, _}

    {:ok, _} =
      SharingSettings.run(%{
        actor: Tejente.Shared.Actor.user(ana_user.id, []),
        network: "estudio",
        email_document_notices: true
      })

    {deps, %{document_id: id}} =
      deposit(%{share_with: ["luis"], title: "Segundo", text: "secreto"})

    {:ok, _} = DeliverNotices.run(deps)

    assert_received {:mail, %{"subject" => subject, "text" => text}}
    assert subject =~ "ana"
    assert text =~ "Segundo"
    assert text =~ "https://red.estudio.es/n/estudio/documents/#{id}"
    refute text =~ "secreto"
  end
end
