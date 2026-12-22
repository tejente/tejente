defmodule TejenteWeb.PdfWebTest do
  # EV14, IN19, IN20 on the web: a PDF sent from Contribute, and its original on the claim page.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Ingest.Application.{ListImports, RunImports}
  alias Tejente.Knowledge.Shared.Infrastructure.{DiskVault, FileReader, OpenRouter, OpenRouterLlm}
  alias TejenteWeb.Composition
  alias TejenteWeb.Test.WebHelpers

  @fixtures Path.expand("../../../../tejente_knowledge/test/fixtures/pdf", __DIR__)
  @roofs "Roofs use a 1.5 mm EPDM membrane."
  @doors "Doors open towards the exit."

  setup %{conn: conn} do
    WebHelpers.with_vault()

    post = fn _url, _headers, _body ->
      claims = for e <- [@roofs, @doors], do: %{text: e, excerpt: e}

      {:ok, 200,
       JSON.encode!(%{
         choices: [%{message: %{content: JSON.encode!(%{claims: claims})}, finish_reason: "stop"}]
       })}
    end

    Application.put_env(:tejente_knowledge, OpenRouter,
      llm_model: "a/chat",
      api_key: "k",
      post: post
    )

    Application.put_env(:tejente_web, Composition,
      vault: DiskVault,
      reader: FileReader,
      llm: OpenRouterLlm
    )

    on_exit(fn -> Application.delete_env(:tejente_knowledge, OpenRouter) end)

    ctx = WebHelpers.network_with_members(conn, "estudio")
    Map.put(ctx, :owner, WebHelpers.owner_conn("estudio", "marta"))
  end

  defp upload(conn, name) do
    {:ok, view, _} = live(conn, "/n/estudio/contribute")
    view |> element("#tab-upload") |> render_click()

    doc =
      file_input(view, "#upload-form", :doc, [
        %{
          name: name <> ".pdf",
          content: File.read!(Path.join(@fixtures, name <> ".pdf")),
          type: "application/pdf"
        }
      ])

    render_upload(doc, name <> ".pdf")
    {view, view |> form("#upload-form", upload: %{area: "rules"}) |> render_submit()}
  end

  # in this process, which owns the sandbox connection
  defp run_imports do
    {:ok, config, _} = Composition.load_config("estudio")
    d = Composition.deps("estudio", config)
    :ok = d.network_status.record(d.scope, :active)
    {:ok, _} = RunImports.run(d)
  end

  defp imports do
    {:ok, %{imports: imports}} = ListImports.run(WebHelpers.deps("estudio"), "ana", %{})
    imports
  end

  test "EV14 a PDF sent from the web is queued, cited by page and never shown as bytes", %{
    conn: conn,
    owner: owner
  } do
    {view, html} = upload(conn, "two-pages")
    assert html =~ "Documento (.txt, .md, .pdf, hasta 10 MB)"
    assert render(view) =~ "Documento enviado"
    run_imports()

    d = WebHelpers.deps("estudio")
    proposals = d.claims.list(d.scope, %{states: [:proposed]})

    cited =
      for p <- proposals, into: %{} do
        {p.text, Enum.map(d.fragments.linked(d.scope, p.id), & &1.page)}
      end

    assert cited == %{@roofs => [1], @doors => [2]}

    ids = Enum.map(proposals, & &1.id)

    {:ok, _} =
      Decide.run(d, "marta", %{request_id: "approve-pdf", ids: ids, action: :approve})

    {:ok, claim, _} = live(owner, "/n/estudio/claims/#{hd(ids)}")
    html = claim |> element("#open-source") |> render_click()

    assert html =~ "El original no es un archivo de texto"
    assert has_element?(claim, ~s(#source a[href^="/n/estudio/documents/"]))
    refute html =~ "%PDF"
    refute html =~ "endobj"
  end

  test "IN19 a PDF with a password is refused on the screen, with no job", %{conn: conn} do
    {_view, html} = upload(conn, "password")
    assert html =~ "El PDF pide contraseña"
    assert imports() == []
  end

  test "IN20 a scan and a blank page are told in the list of the documents sent", %{conn: conn} do
    upload(conn, "scan")
    upload(conn, "blank-page")
    run_imports()

    {:ok, _view, html} = live(conn, "/n/estudio/contribute")
    assert html =~ "El PDF no tiene texto"
    assert html =~ "Páginas sin texto, no leídas: 2"
  end
end
