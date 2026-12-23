defmodule TejenteWeb.ContributeLiveTest do
  # WB11: Aportar (mock-up Aportar): write one claim or send a document.
  use TejenteWeb.Test.ConnCase, async: false

  alias TejenteWeb.Test.WebHelpers

  @wool "Ventilated facade insulation uses 8 cm mineral wool in zone B."
  @source "drive://minutes/2026-12-04.pdf"

  setup %{conn: conn} do
    WebHelpers.with_vault()
    ctx = WebHelpers.network_with_members(conn, "estudio")
    Map.put(ctx, :owner, WebHelpers.owner_conn("estudio", "marta"))
  end

  defp write(view, area, text, extra \\ %{}) do
    fields = Map.merge(%{area: area, text: text, location: @source}, extra)
    view |> form("#write-form", write: fields) |> render_submit()
  end

  test "WB11 each area says who approves or that it is published at once", %{conn: conn} do
    {:ok, _view, html} = live(conn, "/n/estudio/contribute")
    assert html =~ "projects"
    assert html =~ "se publica al momento"
    assert html =~ "rules"
    assert html =~ "la revisa Partner"
  end

  test "WB11 an open area publishes at once and says so", %{conn: conn} do
    {:ok, view, _} = live(conn, "/n/estudio/contribute")
    html = write(view, "projects", @wool)
    assert html =~ "Publicada"
    assert html =~ "Abrir ficha"
  end

  test "WB11 a reviewed area queues the proposal for its owner, who sees it in the inbox", %{
    conn: conn,
    owner: owner
  } do
    {:ok, view, _} = live(conn, "/n/estudio/contribute")
    assert write(view, "rules", @wool) =~ "Enviada a revisión"

    {:ok, _view, html} = live(owner, "/n/estudio/decide")
    assert html =~ "8 cm mineral wool"
  end

  test "WB11 a possible duplicate is warned about and offers a change instead", %{conn: conn} do
    WebHelpers.propose("estudio", "marta", "projects", @wool)
    {:ok, view, _} = live(conn, "/n/estudio/contribute")

    html = write(view, "projects", @wool, %{location: "drive://other"})
    assert html =~ "Parece que la red ya lo sabe"
    assert html =~ "Proponer un cambio"
    assert has_element?(view, "#send-anyway")

    view |> element("#send-anyway") |> render_click()
    assert render(view) =~ "Publicada"
  end

  test "WB11 forbidden data is rejected naming the rule, and nothing is stored", %{conn: conn} do
    {:ok, view, _} = live(conn, "/n/estudio/contribute")
    html = write(view, "projects", "Write to ana@example.com for the key.")
    assert html =~ "No se ha enviado"
    assert html =~ "Forbidden data (email)"
    refute has_element?(view, "#duplicate")
  end

  test "WB11 a source and a text are required", %{conn: conn} do
    {:ok, view, _} = live(conn, "/n/estudio/contribute")
    assert write(view, "projects", "  ") =~ "Text is required"

    assert write(view, "projects", @wool, %{location: ""}) =~
             "Every claim needs a source location"
  end

  test "WB11 a proposal about a claim is a change of it", %{conn: conn} do
    %{claim_id: id} = WebHelpers.propose("estudio", "marta", "projects", @wool)
    {:ok, view, html} = live(conn, "/n/estudio/contribute?about=#{id}")
    assert html =~ "Propones un cambio de esta ficha"
    assert html =~ "8 cm mineral wool"

    html =
      write(view, "projects", "Ventilated facade insulation uses 10 cm mineral wool in zone B.")

    # the area is open: the change is published at once
    assert html =~ "Publicada"
  end

  test "WB19 a weak question arrives already written", %{conn: conn} do
    q = "Que lana usamos en la fachada ventilada?"

    {:ok, view, _html} = live(conn, "/n/estudio/contribute?" <> URI.encode_query(question: q))

    assert view |> element("#write_text") |> render() =~ q
  end

  test "WB11 a document is sent, listed with its state, and refused over 10 MB or in other formats",
       %{conn: conn} do
    {:ok, view, _} = live(conn, "/n/estudio/contribute")
    view |> element("#tab-upload") |> render_click()

    doc =
      file_input(view, "#upload-form", :doc, [
        %{name: "acta.md", content: "# Acta\nWool 8 cm.", type: "text/markdown"}
      ])

    assert render_upload(doc, "acta.md") =~ "acta.md"
    html = view |> form("#upload-form", upload: %{area: "rules"}) |> render_submit()
    assert html =~ "Documento enviado"
    assert html =~ "acta.md" or html =~ "drive://"
    assert html =~ "pendiente"

    bad =
      file_input(view, "#upload-form", :doc, [
        %{name: "malware.exe", content: "x", type: "application/octet-stream"}
      ])

    assert {:error, [[_, :not_accepted]]} = render_upload(bad, "malware.exe")

    big =
      file_input(view, "#upload-form", :doc, [
        %{name: "big.txt", content: String.duplicate("a", 10_000_001), type: "text/plain"}
      ])

    assert {:error, [[_, :too_large]]} = render_upload(big, "big.txt")
  end

  test "WB11 sending a document needs a file, and a suspended network cannot receive one", %{
    conn: conn
  } do
    {:ok, view, _} = live(conn, "/n/estudio/contribute")
    view |> element("#tab-upload") |> render_click()

    assert view |> form("#upload-form", upload: %{area: "rules"}) |> render_submit() =~
             "Elige un archivo"

    {:ok, _} =
      Tejente.Networks.Networks.Application.SuspendNetwork.run(%{
        actor: Tejente.Shared.Actor.system(),
        id: "estudio"
      })

    {:ok, view, html} = live(conn, "/n/estudio/contribute")
    assert html =~ "suspendida"
    refute has_element?(view, "#write-form button[type=submit]")
  end
end
