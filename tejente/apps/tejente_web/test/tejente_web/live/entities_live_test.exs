defmodule TejenteWeb.EntitiesLiveTest do
  # EN25-EN30 (SPRINT-023): the panel of entities. The tree area → type → entities filtered by who looks, the
  # card with what hangs on it, alta and edición for who writes, the types for the owner of the area, the
  # connection of a system, which is set elsewhere, and deleting with its tombstone.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Knowledge.Entities.Application.{Create, DeclareType, Get, Link}
  alias Tejente.Knowledge.Work.Application.Create, as: CreateWork
  alias TejenteWeb.Test.{AuthHelpers, McpHelpers, WebHelpers}

  @areas [
    %{
      "id" => "projects",
      "owner" => "role:partner",
      "policy" => %{"level" => "open", "forbiddenData" => ["email"]}
    },
    %{
      "id" => "secret",
      "owner" => "role:partner",
      "policy" => %{"level" => "open", "defaultVisibility" => "role:partner"}
    }
  ]

  @text "Benimaclet settles its invoices in 30 days and wants Tuesday deliveries."

  setup %{conn: conn} do
    network = McpHelpers.create_network("estudio", @areas)

    marta = AuthHelpers.create_user()
    McpHelpers.add_member(network, marta, "marta", ["role:partner"])
    {ana_conn, ana} = AuthHelpers.log_in(conn)
    McpHelpers.add_member(network, ana, "ana", [])
    {boss_conn, boss} = AuthHelpers.log_in(build_conn())
    McpHelpers.add_member(network, boss, "boss", [], true)

    owner = Phoenix.ConnTest.init_test_session(build_conn(), %{"user_token" => marta.token})
    d = WebHelpers.deps(network)

    for {area, name, kind} <- [
          {"projects", "cliente", :generic},
          {"projects", "sistema", :system},
          {"secret", "paciente", :generic}
        ] do
      {:ok, _} =
        DeclareType.run(d, "marta", %{request_id: unique(), area: area, name: name, kind: kind})
    end

    %{owner: owner, ana: ana_conn, boss: boss_conn, d: d}
  end

  defp unique, do: "r-#{System.unique_integer([:positive])}"

  defp entity!(d, fields \\ %{}) do
    {:ok, %{entity_id: id}} =
      Create.run(
        d,
        "ana",
        Map.merge(
          %{
            request_id: unique(),
            area: "projects",
            type: "cliente",
            name: "Residencial Benimaclet"
          },
          fields
        )
      )

    id
  end

  defp claim!(_d, text) do
    %{claim_id: id} = WebHelpers.propose("estudio", "marta", "projects", text)
    id
  end

  defp hang!(d, entity, target),
    do: {:ok, _} = Link.run(d, "ana", %{request_id: unique(), id: entity, target: target})

  describe "the tree and the search" do
    test "EN25 the tree lists the areas and types that exist with how many entities each has", %{
      ana: conn,
      d: d
    } do
      entity!(d)
      entity!(d, %{name: "Mislata"})

      {:ok, view, _html} = live(conn, "/n/estudio/entities")
      assert has_element?(view, "#area-projects")
      assert has_element?(view, "#area-projects", "2")

      view |> element(~s(button[phx-value-id="area:projects"])) |> render_click()
      assert has_element?(view, "#type-projects-cliente")

      view |> element(~s(button[phx-value-id="type:projects/cliente"])) |> render_click()
      assert has_element?(view, ~s([data-entity] strong), "Residencial Benimaclet")
      assert has_element?(view, ~s([data-entity] strong), "Mislata")
    end

    test "EN25 whoever cannot see the area does not see its types or entities; an owner does", %{
      ana: ana,
      owner: owner,
      d: d
    } do
      {:ok, %{entity_id: _}} =
        Create.run(d, "marta", %{
          request_id: unique(),
          area: "secret",
          type: "paciente",
          name: "Hidden Patient"
        })

      {:ok, view, html} = live(ana, "/n/estudio/entities")
      refute has_element?(view, "#area-secret")
      refute html =~ "paciente"
      refute html =~ "Hidden Patient"

      {:ok, view, _} = live(owner, "/n/estudio/entities")
      assert has_element?(view, "#area-secret")
    end

    test "EN25 the search finds by name, alias and identifier, and by nothing of a hidden area",
         %{
           ana: conn,
           d: d
         } do
      entity!(d, %{aliases: ["Benimaclet SL"], external_id: "CLI-0042"})

      {:ok, _} =
        Create.run(d, "marta", %{
          request_id: unique(),
          area: "secret",
          type: "paciente",
          name: "Benimaclet Patient"
        })

      {:ok, view, _} = live(conn, "/n/estudio/entities")

      for q <- ["Benimaclet SL", "cli-0042", "residencial"] do
        view |> form("#entity-search", %{q: q}) |> render_change()
        assert_patch(view)
        assert has_element?(view, "#entity-results [data-entity]", "Residencial Benimaclet")
        refute has_element?(view, "#entity-results", "Patient")
      end

      view |> form("#entity-search", %{q: "nothing like this"}) |> render_change()
      assert_patch(view)
      assert has_element?(view, "#entity-results-empty")
    end

    test "EN25 the entry is in the menu, and the tree follows the network", %{
      ana: conn,
      d: d
    } do
      {:ok, explore, _} = live(conn, "/n/estudio")
      assert has_element?(explore, "#tile-entities")

      {:ok, view, _} = live(conn, "/n/estudio/entities")
      refute has_element?(view, "#area-projects", "1 ")
      entity!(d)
      send(view.pid, {:network_changed, "estudio"})
      assert render(view) =~ "area-projects"
      assert has_element?(view, "#area-projects")
    end
  end

  describe "the card" do
    test "EN26 shows the fields and what hangs on it, with links to the claim and the work", %{
      ana: conn,
      d: d
    } do
      id = entity!(d, %{aliases: ["Benimaclet SL"], external_id: "CLI-0042"})
      claim = claim!(d, @text)

      {:ok, %{work_id: work}} =
        CreateWork.run(d, "marta", %{
          request_id: unique(),
          area: "projects",
          title: "Review the contract"
        })

      hang!(d, id, claim)
      hang!(d, id, work)

      {:ok, view, _} = live(conn, "/n/estudio/entities/#{id}")
      assert has_element?(view, "h1", "Residencial Benimaclet")
      assert has_element?(view, "#entity-card", "Benimaclet SL")
      assert has_element?(view, "#entity-card", "CLI-0042")

      assert has_element?(
               view,
               ~s(#entity-claims [data-claim="#{claim}"] a[href$="/claims/#{claim}"])
             )

      assert has_element?(
               view,
               ~s(#entity-works [data-work="#{work}"] a[href$="/work/#{work}"]),
               "Review the contract"
             )

      assert has_element?(view, "#entity-gaps")
      assert has_element?(view, ~s(#entity-history [data-kind="created"]))
    end

    test "EN26 an entity of an area one cannot see sends back to the list, as for a missing one",
         %{
           ana: conn,
           d: d
         } do
      {:ok, %{entity_id: hidden}} =
        Create.run(d, "marta", %{
          request_id: unique(),
          area: "secret",
          type: "paciente",
          name: "Hidden Patient"
        })

      assert {:error, {:live_redirect, %{to: "/n/estudio/entities"}}} =
               live(conn, "/n/estudio/entities/#{hidden}")

      assert {:error, {:live_redirect, %{to: "/n/estudio/entities"}}} =
               live(conn, "/n/estudio/entities/entity_missing")
    end
  end

  describe "create and edit" do
    test "EN27 whoever writes creates an entity from the form and lands on its card", %{
      ana: conn
    } do
      {:ok, view, _} = live(conn, "/n/estudio/entities/new")

      view
      |> form("#entity-form",
        e: %{
          name: "Residencial Benimaclet",
          aliases: "Benimaclet SL, Res. Benimaclet",
          external_id: "CLI-0042"
        }
      )
      |> render_submit()

      {path, _flash} = assert_redirect(view)
      assert path =~ ~r{/n/estudio/entities/entity_}

      {:ok, card, _} = live(conn, path)
      assert has_element?(card, "#entity-card", "Res. Benimaclet")
      assert has_element?(card, "#entity-card", "CLI-0042")
    end

    test "EN27 a refusal of the use case is shown beside its field: forbidden data, a repeated identifier",
         %{ana: conn, d: d} do
      entity!(d, %{external_id: "CLI-9"})
      {:ok, view, _} = live(conn, "/n/estudio/entities/new")

      html =
        view
        |> form("#entity-form", e: %{name: "write to ana@example.com", external_id: "CLI-1"})
        |> render_submit()

      assert html =~ ~s(id="e-name-error")
      refute html =~ ~s(id="e-external-id-error")

      html =
        view
        |> form("#entity-form", e: %{name: "Another", external_id: "CLI-9"})
        |> render_submit()

      assert html =~ ~s(id="e-external-id-error")
    end

    test "EN27 the card is edited, and the history says who and why", %{ana: conn, d: d} do
      id = entity!(d)
      {:ok, view, _} = live(conn, "/n/estudio/entities/#{id}/edit")

      view
      |> form("#entity-form",
        e: %{name: "Benimaclet Residencial", reason: "The CRM calls it that"}
      )
      |> render_submit()

      assert_redirect(view)
      {:ok, card, _} = live(conn, "/n/estudio/entities/#{id}")
      assert has_element?(card, "h1", "Benimaclet Residencial")
      assert has_element?(card, ~s(#entity-history [data-kind="edited"]), "The CRM calls it that")
    end
  end

  describe "types" do
    test "EN28 the owner of the area declares and retires a type; whoever only writes does not see the section",
         %{owner: owner, ana: ana} do
      {:ok, view, _} = live(owner, "/n/estudio/entities")
      assert has_element?(view, "#entity-types")

      view
      |> form("#type-form",
        t: %{area: "projects", name: "proveedor", kind: "generic", description: ""}
      )
      |> render_submit()

      assert has_element?(view, ~s(#entity-types-table [data-type="proveedor"]))

      view
      |> element(~s(#entity-types-table [data-type="proveedor"] button))
      |> render_click()

      refute has_element?(view, ~s(#entity-types-table [data-type="proveedor"]))

      {:ok, view, _} = live(ana, "/n/estudio/entities")
      refute has_element?(view, "#entity-types")
    end

    test "EN28 a type with entities has no retire button", %{owner: owner, d: d} do
      entity!(d)
      {:ok, view, _} = live(owner, "/n/estudio/entities")
      assert has_element?(view, ~s(#entity-types-table [data-type="cliente"]))
      refute has_element?(view, ~s(#entity-types-table [data-type="cliente"] button))
    end
  end

  describe "the connection of a system" do
    @address "https://crm.example.com/secret-path"

    setup %{d: d} do
      {:ok, %{entity_id: id}} =
        Create.run(d, "ana", %{
          request_id: unique(),
          area: "projects",
          type: "sistema",
          name: "CRM"
        })

      # what the release before stored
      entity = %{d.entities.get(d.scope, id) | webhook_url: @address, trusted: true}
      d.uow.in_area(d.scope, "projects", fn tx -> :ok = d.entities.save(tx, entity) end)

      %{system: id}
    end

    defp shows_no_connection(view) do
      html = render(view)
      refute html =~ "secret-path"
      refute html =~ ~r/trust|de confianza/i
      refute has_element?(view, "#e-webhook")
      refute has_element?(view, "#e-trusted")
    end

    test "EN30 the card and the form say where the connection is set, with no link for a member",
         %{ana: conn, system: id} do
      {:ok, card, _} = live(conn, "/n/estudio/entities/#{id}")
      assert has_element?(card, "#entity-connection", "Configuraciones > Sistemas externos")
      refute has_element?(card, "#entity-connection a")
      shows_no_connection(card)

      {:ok, form, _} = live(conn, "/n/estudio/entities/#{id}/edit")
      assert has_element?(form, "#kind-system", "Configuraciones > Sistemas externos")
      refute has_element?(form, "#kind-system a")
      shows_no_connection(form)
    end

    test "EN30 the administrator gets the link to the external systems", %{boss: conn, system: id} do
      link = ~s(a[href="/n/estudio/settings/systems"])

      {:ok, card, _} = live(conn, "/n/estudio/entities/#{id}")
      assert has_element?(card, "#entity-connection #{link}")
      shows_no_connection(card)

      {:ok, form, _} = live(conn, "/n/estudio/entities/#{id}/edit")
      assert has_element?(form, "#kind-system #{link}")
      shows_no_connection(form)
    end

    test "EN6 saving a system from the panel keeps what is stored", %{
      boss: conn,
      system: id,
      d: d
    } do
      {:ok, view, _} = live(conn, "/n/estudio/entities/#{id}/edit")
      view |> form("#entity-form", e: %{name: "CRM nuevo"}) |> render_submit()
      assert_redirect(view)

      assert %{name: "CRM nuevo", webhook_url: @address, trusted: true} =
               d.entities.get(d.scope, id)

      assert {:ok, shown} = Get.run(d, "boss", %{id: id})
      refute inspect(shown) =~ "secret-path"
    end
  end

  describe "deleting" do
    test "EN20 whoever neither owns the area nor administers the network has no delete button", %{
      ana: conn,
      d: d
    } do
      id = entity!(d)
      {:ok, view, _} = live(conn, "/n/estudio/entities/#{id}")
      refute has_element?(view, "#entity-delete")
    end

    test "EN20 the owner deletes with a reason and a confirmation; the claims that hung only on it go",
         %{owner: owner, d: d} do
      id = entity!(d, %{aliases: ["Benimaclet SL"]})
      claim = claim!(d, @text)
      hang!(d, id, claim)

      {:ok, view, _} = live(owner, "/n/estudio/entities/#{id}")
      view |> element("#entity-delete") |> render_click()
      assert has_element?(view, "#entity-delete-panel")

      # the confirmation and the reason are needed
      html = view |> form("#delete-form", %{reason: "Request 12"}) |> render_submit()
      assert html =~ ~s(role="alert")
      assert {:ok, %{id: ^id}} = Get.run(d, "marta", %{id: id})

      view
      |> form("#delete-form", %{reason: "Request 12", confirm: "true"})
      |> render_submit()

      {path, flash} = assert_redirect(view)
      assert path == "/n/estudio/entities"
      assert flash["info"] =~ "1"

      assert {:error, %{code: :gone}} = Get.run(d, "marta", %{id: id})
      assert d.claims.get(d.scope, claim) == nil

      {:ok, tomb, html} = live(owner, "/n/estudio/entities/#{id}")
      assert has_element?(tomb, "#entity-tombstone", "Request 12")
      assert has_element?(tomb, "#entity-tombstone", id)
      refute html =~ "Benimaclet"
    end

    test "EN20 the administrator deletes too, though it owns no area", %{boss: conn, d: d} do
      id = entity!(d)
      {:ok, view, _} = live(conn, "/n/estudio/entities/#{id}")
      assert has_element?(view, "#entity-delete")
    end

    test "EN20 an empty reason is refused and nothing is deleted", %{owner: owner, d: d} do
      id = entity!(d)
      {:ok, view, _} = live(owner, "/n/estudio/entities/#{id}")
      view |> element("#entity-delete") |> render_click()

      html = view |> form("#delete-form", %{reason: "  ", confirm: "true"}) |> render_submit()
      assert html =~ ~s(id="d-reason-error")
      assert {:ok, _} = Get.run(d, "marta", %{id: id})
    end
  end

  describe "the screen at 390 px, with a visible focus" do
    @css Path.expand("../../../assets/css/app.css", __DIR__)

    test "EN29 the facts of the card pile up in one column below 560 px and the rows wrap" do
      css = File.read!(@css)

      assert css =~
               ~r/@media \(max-width: 560px\) \{\s*\.cj-ent-facts \{ grid-template-columns: minmax\(0, 1fr\)/

      assert css =~ ".cj-ent-head { display: flex; flex-wrap: wrap;"
      assert css =~ ".cj-ent-list > li { padding: 10px 14px; display: flex; flex-wrap: wrap;"
      # no width in pixels that a phone cannot hold
      refute css
             |> String.split("Entities (SPRINT-023)")
             |> List.last()
             |> String.match?(~r/(?<![-a-z])width:\s*[4-9]\d\dpx/)
    end

    test "EN29 every control of the screen is a real button, link, field or select (the focus ring of .cj covers them)",
         %{owner: owner, d: d} do
      id = entity!(d)
      {:ok, view, _} = live(owner, "/n/estudio/entities/#{id}")
      html = view |> element("#entity-delete") |> render_click() && render(view)
      tags = html |> LazyHTML.from_fragment() |> LazyHTML.query("[phx-click]") |> LazyHTML.tag()
      # nothing clickable is a div or a span: it would have no focus
      assert tags != [] and Enum.all?(tags, &(&1 in ["button", "a"]))
      assert File.read!(@css) =~ ".cj *:focus-visible { outline: 3px solid var(--cj-action)"
    end
  end
end
