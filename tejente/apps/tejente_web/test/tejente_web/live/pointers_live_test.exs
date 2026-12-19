defmodule TejenteWeb.PointersLiveTest do
  # PT34, PT35 (SPRINT-026): the panel of pointers in a network of simulation the test creates. The list with the
  # health of each and its filters, the card with its instructions, destination, links and history, verifying,
  # marking broken and retiring, what is not seen, and the two days of the network settings.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Entities.Application.{Create, DeclareType}
  alias Tejente.Knowledge.Pointers.Application.{Health, Link, Propose, Revise, Verify}
  alias Tejente.Networks.Settings.Application.UpdateNetworkSettings
  alias Tejente.Shared.Actor
  alias TejenteWeb.Test.{AuthHelpers, McpHelpers, WebHelpers}

  @areas [
    %{"id" => "projects", "owner" => "role:partner", "policy" => %{"level" => "open"}},
    %{
      "id" => "secret",
      "owner" => "role:partner",
      "policy" => %{"level" => "open", "defaultVisibility" => "role:partner"}
    }
  ]

  defmodule InTwoDays do
    @moduledoc false
    def now(_scope), do: DateTime.add(DateTime.utc_now(), 2 * 86_400)
  end

  @css Path.expand("../../../assets/css/app.css", __DIR__)

  setup %{conn: conn} do
    network = McpHelpers.create_network("estudio", @areas)

    marta = AuthHelpers.create_user()
    McpHelpers.add_member(network, marta, "marta", ["role:partner"])
    {ana_conn, ana} = AuthHelpers.log_in(conn)
    McpHelpers.add_member(network, ana, "ana", [])
    {_, boss} = AuthHelpers.log_in(build_conn())
    McpHelpers.add_member(network, boss, "boss", [], true)

    owner = Phoenix.ConnTest.init_test_session(build_conn(), %{"user_token" => marta.token})
    d = WebHelpers.deps(network)

    for area <- ["projects", "secret"] do
      {:ok, _} =
        DeclareType.run(d, "marta", %{
          request_id: unique(),
          area: area,
          name: "sistema",
          kind: :system
        })
    end

    erp = entity!(d, "projects", "ERP")

    %{owner: owner, ana: ana_conn, d: d, erp: erp, admin: Actor.user(boss.id, [])}
  end

  defp unique, do: "r-#{System.unique_integer([:positive])}"

  defp entity!(d, area, name) do
    {:ok, %{entity_id: id}} =
      Create.run(d, "marta", %{request_id: unique(), area: area, type: "sistema", name: name})

    id
  end

  defp pointer!(d, destination, fields) do
    cmd =
      Map.merge(
        %{
          request_id: unique(),
          area: "projects",
          name: "ERP clients",
          description: "Billing data of the clients",
          destination: destination,
          mcp: %{name: "erp-mcp"},
          tool: "get_client"
        },
        fields
      )

    {:ok, %{pointer_id: id}} = Propose.run(d, "marta", cmd)
    id
  end

  defp active!(d, destination, fields \\ %{}) do
    id = pointer!(d, destination, fields)
    {:ok, _} = Decide.run(d, "marta", %{request_id: unique(), ids: [id], action: :approve})
    id
  end

  defp broken!(d, id),
    do:
      {:ok, _} =
        Verify.run(d, "ana", %{request_id: unique(), id: id, outcome: :broken, reason: "Gone"})

  defp open!(conn, id) do
    {:ok, view, html} = live(conn, "/n/estudio/pointers/#{id}")
    {view, html}
  end

  describe "the list" do
    test "PT35 shows the health of each and filters by status, area and words", %{
      ana: conn,
      d: d,
      erp: erp
    } do
      active!(d, erp, %{name: "Good one"})
      broken = active!(d, erp, %{name: "Broken one"})
      broken!(d, broken)
      pointer!(d, erp, %{name: "Waiting one"})

      {:ok, view, _} = live(conn, "/n/estudio/pointers")
      assert has_element?(view, ~s([data-pointer="Good one"] [data-status="ok"]))
      assert has_element?(view, ~s([data-pointer="Broken one"] [data-status="broken"]))
      # a proposal of another is not ana's to see
      refute has_element?(view, ~s([data-pointer="Waiting one"]))

      view
      |> element("#pointer-filters")
      |> render_change(%{"f" => %{"status" => "broken", "area" => "", "q" => ""}})

      assert_patch(view, "/n/estudio/pointers?status=broken")
      assert has_element?(view, ~s([data-pointer="Broken one"]))
      refute has_element?(view, ~s([data-pointer="Good one"]))

      {:ok, view, _} = live(conn, "/n/estudio/pointers?q=good&area=projects")
      assert has_element?(view, ~s([data-pointer="Good one"]))
      refute has_element?(view, ~s([data-pointer="Broken one"]))

      {:ok, view, _} = live(conn, "/n/estudio/pointers?area=secret")
      assert has_element?(view, "#pointers-empty")
    end

    test "PT35 the owner finds what waits for approval, and Explore leads here", %{
      owner: conn,
      d: d,
      erp: erp
    } do
      pointer!(d, erp, %{name: "Waiting one"})

      {:ok, view, _} = live(conn, "/n/estudio/pointers?status=pending")
      assert has_element?(view, ~s([data-pointer="Waiting one"] [data-status="proposed"]))

      {:ok, view, _} = live(conn, "/n/estudio/explore")
      assert has_element?(view, ~s(#also-pointers[href="/n/estudio/pointers"]))
    end

    test "PT35 a pointer to what a person does not see is nowhere for them", %{ana: conn, d: d} do
      hidden = entity!(d, "secret", "Black box")
      id = active!(d, hidden, %{name: "Box pointer"})

      {:ok, _view, html} = live(conn, "/n/estudio/pointers")
      refute html =~ "Box pointer"
      refute html =~ "Black box"

      assert {:error, {:live_redirect, %{to: "/n/estudio/pointers"}}} =
               live(conn, "/n/estudio/pointers/#{id}")
    end
  end

  describe "the card" do
    test "PT35 instructions, destination, links, history and the change that waits", %{
      owner: conn,
      d: d,
      erp: erp
    } do
      id = active!(d, erp)

      %{claim_id: claim} =
        WebHelpers.propose("estudio", "marta", "projects", "Invoices in 30 days.")

      {:ok, _} =
        Link.run(d, "marta", %{request_id: unique(), id: id, target: claim, use_note: "Read it."})

      {:ok, _} =
        Revise.run(d, "marta", %{request_id: unique(), id: id, tool: "get_customer"})

      {view, html} = open!(conn, id)
      assert has_element?(view, "#pointer-instructions", "get_client")
      assert has_element?(view, "#pointer-pending")
      assert has_element?(view, "#pointer-destination", "ERP")
      assert has_element?(view, ~s([data-link="#{claim}"]), "Invoices in 30 days.")
      assert has_element?(view, ~s([data-link="#{claim}"]), "Read it.")
      assert has_element?(view, ~s(tr[data-kind="approved"]))
      assert has_element?(view, ~s(#pointer-health [data-status="ok"]))
      assert html =~ "ERP clients"
    end

    test "PT35 who writes verifies and marks broken with a reason; only the owner retires", %{
      ana: conn,
      d: d,
      erp: erp
    } do
      id = active!(d, erp)
      {view, _} = open!(conn, id)
      refute has_element?(view, "#pointer-retire")

      view |> element("#pointer-broken") |> render_click()
      view |> form("#pointer-form", %{"reason" => "  "}) |> render_submit()
      assert has_element?(view, ".cj-error", "Escribe el motivo.")

      view |> form("#pointer-form", %{"reason" => "Server gone"}) |> render_submit()
      assert has_element?(view, ~s(#pointer-health [data-status="broken"]))
      assert has_element?(view, "#pointer-warning", "Server gone")
      assert has_element?(view, ~s(tr[data-kind="marked_broken"]), "Server gone")

      view |> element("#pointer-verify") |> render_click()
      assert has_element?(view, ~s(#pointer-health [data-status="ok"]))
      refute has_element?(view, "#pointer-warning")
      assert has_element?(view, ~s(tr[data-kind="verified"]))
    end

    test "PT35 the owner retires it with a reason", %{owner: conn, d: d, erp: erp} do
      id = active!(d, erp)
      {view, _} = open!(conn, id)

      view |> element("#pointer-retire") |> render_click()
      view |> form("#pointer-form", %{"reason" => "Replaced"}) |> render_submit()
      assert has_element?(view, ~s(#pointer-health [data-status="retired"]))
      refute has_element?(view, "#pointer-verify")
    end

    test "PT35 is in Spanish for who reads in Spanish", %{owner: conn, d: d, erp: erp} do
      id = active!(d, erp)
      conn = Plug.Test.init_test_session(conn, %{"locale" => "es"})
      {:ok, _view, html} = live(conn, "/n/estudio/pointers/#{id}")
      assert html =~ "Instrucciones vigentes"
      assert html =~ "Verificar: funciona"
    end
  end

  describe "the screen at 390 px, with a visible focus" do
    test "PT35 it uses the lists and facts that pile up in one column, and real controls", %{
      owner: conn,
      d: d,
      erp: erp
    } do
      id = active!(d, erp)
      {view, html} = open!(conn, id)

      for class <- ["cj-ent-facts", "cj-table-wrap", "cj-card"], do: assert(html =~ class)

      css = File.read!(@css)

      assert css =~
               ~r/@media \(max-width: 560px\) \{\s*\.cj-ent-facts \{ grid-template-columns: minmax\(0, 1fr\)/

      assert css =~ ".cj *:focus-visible { outline: 3px solid var(--cj-action)"

      view |> element("#pointer-broken") |> render_click()
      tags = view |> render() |> LazyHTML.from_fragment() |> LazyHTML.query("[phx-click]")
      assert Enum.all?(LazyHTML.tag(tags), &(&1 in ["button", "a"]))
    end
  end

  describe "the two days of the network settings" do
    test "PT34 changing them changes when it is stale and when the gap opens", %{
      admin: admin,
      d: d,
      erp: erp
    } do
      broken = active!(d, erp, %{name: "Broken one"})
      fine = active!(d, erp, %{name: "Fine one"})
      broken!(d, broken)

      later = fn -> %{WebHelpers.deps("estudio") | clock: InTwoDays} end

      # with the fixed days, two days later: neither stale nor a gap
      assert {:ok, %{stale: [], gaps: []}} = Health.run(later.())

      {:ok, _} =
        UpdateNetworkSettings.run(%{
          actor: admin,
          network: "estudio",
          pointer_freshness_days: 1,
          pointer_unanswered_days: 1
        })

      assert {:ok, %{stale: [^fine], gaps: [_]}} = Health.run(later.())
    end

    test "PT34 a value that is not a number of days is refused", %{admin: admin} do
      assert {:error, _} =
               UpdateNetworkSettings.run(%{
                 actor: admin,
                 network: "estudio",
                 pointer_freshness_days: 0
               })
    end
  end
end
