defmodule TejenteWeb.CitationsLiveTest do
  # EV16, EV17 (SPRINT-086): the citations of a claim on its page and on the review screen.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Documents.Application.{RetireDocument, ShareDocument}
  alias Tejente.Knowledge.Ingest.Application.{Ingest, RunImports}
  alias Tejente.Knowledge.Shared.Infrastructure.{DiskVault, OpenRouter, OpenRouterLlm}
  alias TejenteWeb.Composition
  alias TejenteWeb.Test.{McpHelpers, WebHelpers}

  defmodule Paged do
    @moduledoc "A reader with pages for the test: a form feed ends a page."
    @behaviour Tejente.Knowledge.Shared.Domain.Ports.DocumentReader

    @impl true
    def types, do: [{"text/plain", ".txt"}]

    @impl true
    def check(_content, _media_type), do: :ok

    @impl true
    def read(content, _media_type) do
      {:ok,
       for(
         {text, page} <- content |> String.split("\f") |> Enum.with_index(1),
         do: %{page: page, text: String.trim(text)}
       )}
    end
  end

  @rule "Roofs always use a membrane of EPDM."
  @walls "walls take mineral wool of eight centimetres"
  # long enough to be cut on the screen
  @long "Doors open towards the exit " <> String.duplicate("and stay clear of the stairs ", 30)
  @hostile "<script>alert('x')</script> & <b>bold</b>"

  setup %{conn: conn} do
    WebHelpers.with_vault()

    claims =
      for {text, excerpt} <- [
            {@rule, @rule},
            {@rule, @rule},
            {@rule, @rule},
            {"Walls take mineral wool.", @walls},
            {"Doors open towards the exit.", @long},
            {"Signs are plain text.", @hostile}
          ],
          do: %{text: text, excerpt: excerpt}

    post = fn _url, _headers, _body ->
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
      reader: Paged,
      llm: OpenRouterLlm
    )

    on_exit(fn -> Application.delete_env(:tejente_knowledge, OpenRouter) end)

    network =
      McpHelpers.create_network("estudio", [
        %{
          "id" => "rules",
          "owner" => "role:partner",
          "policy" => %{
            "level" => "reviewed",
            "delegations" => [%{"to" => "ana", "actions" => ["approve", "reject"]}]
          }
        }
      ])

    marta = TejenteWeb.Test.AuthHelpers.create_user()
    McpHelpers.add_member(network, marta, "marta", ["role:partner"])
    {conn, ana} = TejenteWeb.Test.AuthHelpers.log_in(conn)
    McpHelpers.add_member(network, ana, "ana", [])

    owner =
      Phoenix.ConnTest.init_test_session(Phoenix.ConnTest.build_conn(), %{
        "user_token" => marta.token
      })

    content =
      Enum.join(
        [
          @rule,
          "Nothing here.",
          @rule <> " " <> @hostile,
          "Page four says that walls take mineral",
          "wool of eight centimetres. " <> @long,
          "Nothing here either.",
          @rule
        ],
        "\f"
      )

    %{conn: conn, owner: owner, content: content}
  end

  defp deps do
    d = WebHelpers.deps("estudio")
    :ok = d.network_status.record(d.scope, :active)
    d
  end

  # in this process, which owns the sandbox connection
  defp import!(content) do
    d = deps()

    {:ok, _} =
      Ingest.run(d, "marta", %{
        request_id: "ingest-manual-1",
        area: "rules",
        source: %{
          location: "drive://handbook",
          file: %{content: content, name: "secret-manual.txt", media_type: "text/plain"}
        }
      })

    {:ok, _} = RunImports.run(d)
    proposals = d.claims.list(d.scope, %{states: [:proposed]})
    by_text = Map.new(proposals, &{&1.text, &1.id})
    document = hd(proposals).source.document_id
    %{ids: by_text, document: document}
  end

  # named to somebody, a document stops being for the whole area
  defp restrict!(document) do
    cmd = %{request_id: "share-manual-1", document_id: document, share_with: ["marta"]}
    {:ok, _} = ShareDocument.run(deps(), "marta", cmd)
  end

  defp approve!(ids) do
    cmd = %{request_id: "approve-manual-1", ids: ids, action: :approve}
    {:ok, %{results: results}} = Decide.run(deps(), "marta", cmd)
    assert Enum.all?(results, & &1.ok)
  end

  defp page(conn, id) do
    {:ok, view, html} = live(conn, "/n/estudio/claims/#{id}")
    {view, html}
  end

  defp open(conn, id) do
    {:ok, view, _} = live(conn, "/n/estudio/decide")
    view |> element(~s(#row-#{id} button.cj-list-summary)) |> render_click()
    view
  end

  defp text_of(view, selector),
    do: view |> element(selector) |> render() |> LazyHTML.from_fragment() |> LazyHTML.text()

  test "EV16 the claim page shows document, version, page and excerpt of each citation", %{
    owner: owner,
    content: content
  } do
    %{ids: ids} = import!(content)
    approve!([ids[@rule]])
    {view, _} = page(owner, ids[@rule])

    text = text_of(view, "#citations")

    for n <- [1, 3, 7],
        do: assert(text =~ "secret-manual.txt, versión 1, página #{n}")

    assert view |> element("#citations") |> render() |> String.split("<blockquote") |> length() ==
             4

    assert text =~ @rule
  end

  test "EV16 an excerpt across two pages is one citation, and a long one is cut until asked", %{
    owner: owner,
    content: content
  } do
    %{ids: ids} = import!(content)

    {walls, _} = page(owner, ids["Walls take mineral wool."])
    assert text_of(walls, "#citations") =~ "páginas 4-5"

    {doors, _} = page(owner, ids["Doors open towards the exit."])
    short = text_of(doors, "#citations > .cj-citation > blockquote")
    assert String.length(short) == 601
    assert String.ends_with?(short, "…")
    assert text_of(doors, "#citations details blockquote") == String.trim(@long)
  end

  test "EV16 the text of the document is shown as text, never as markup", %{
    owner: owner,
    content: content
  } do
    %{ids: ids} = import!(content)
    {view, _} = page(owner, ids["Signs are plain text."])

    html = view |> element("#citations") |> render()
    assert html =~ "&lt;script&gt;"
    refute html =~ "<script"
    refute html =~ "<b>"
  end

  test "EV16 the download gives the bytes of that version", %{owner: owner, content: content} do
    %{ids: ids, document: document} = import!(content)

    # a newer version of the document: the citation keeps giving the one it cites
    d = deps()

    {:ok, %{version: 2}} =
      Tejente.Knowledge.Documents.Application.Deposit.run(d, "marta", %{
        request_id: "deposit-second-1",
        area: "rules",
        document_id: document,
        title: "secret-manual.txt",
        file: %{content: "Another text.", name: "secret-manual.txt", media_type: "text/plain"}
      })

    {view, _} = page(owner, ids[@rule])

    assert {:error, {:redirect, %{to: url}}} =
             view |> element("#cite-download-0") |> render_click()

    conn = get(build_conn(), URI.parse(url).path)
    assert conn.status == 200
    assert conn.resp_body == content
  end

  test "EV17 who sees the claim but not the document sees no citation and no hint of one", %{
    conn: conn,
    owner: owner,
    content: content
  } do
    %{ids: ids, document: document} = import!(content)
    restrict!(document)
    id = ids[@rule]

    # ana reviews by delegation and may not read the document
    view = open(conn, id)
    assert has_element?(view, "#approve-#{id}")
    html = render(view)
    refute has_element?(view, "#citations")
    refute html =~ "secret-manual"
    refute html =~ "cite-download"

    {claim, html} = page(conn, id)
    refute has_element?(claim, "#citations")
    refute html =~ "secret-manual"
    refute html =~ "cite-download"
    refute html =~ "Citas"

    # a forged download event gives nothing
    render_hook(claim, "download_citation", %{"document" => document, "version" => "1"})
    refute_redirected(claim)

    # who may read it has them, on both screens
    assert has_element?(open(owner, id), "#citations", "secret-manual.txt")
    approve!([id])
    {claim, _} = page(conn, id)
    refute has_element?(claim, "#citations")
  end

  test "EV16 a retired document leaves no citation and no link", %{
    owner: owner,
    content: content
  } do
    %{ids: ids, document: document} = import!(content)
    {view, _} = page(owner, ids[@rule])
    assert has_element?(view, "#citations")

    cmd = %{request_id: "retire-manual-1", document_id: document}
    {:ok, _} = RetireDocument.run(deps(), "marta", cmd)

    # pressed on a page opened before: nothing to follow, and the section goes
    render_hook(view, "download_citation", %{"document" => document, "version" => "1"})
    refute_redirected(view)
    refute has_element?(view, "#citations")

    {fresh, _} = page(owner, ids[@rule])
    refute has_element?(fresh, "#citations")
  end
end
