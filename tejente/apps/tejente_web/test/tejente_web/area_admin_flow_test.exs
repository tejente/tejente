defmodule TejenteWeb.AreaAdminFlowTest do
  # AR2..AR6 across contexts, on the real adapters and outboxes: the network admin edits and retires areas.
  use TejenteWeb.Test.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Tejente.Knowledge.Forms.Application.{Create, Mark, Publish, Submit}
  alias Tejente.Knowledge.History.Application.History
  alias Tejente.Networks.Settings.Application.{CreateArea, RequestAreaRetirement, UpdateArea}
  alias TejenteWeb.Test.{McpHelpers, WebHelpers}

  setup %{conn: conn} do
    McpHelpers.create_network("estudio", [
      %{"id" => "projects", "owner" => "role:partner", "policy" => %{"level" => "open"}}
    ])

    {conn, admin} = log_in(conn)
    McpHelpers.add_member("estudio", admin, "ana", ["role:partner"], true)
    %{conn: conn, admin: Tejente.Shared.Actor.user(admin.id, [])}
  end

  defp areas, do: settings().areas

  defp settings,
    do:
      Tejente.Networks.Settings.Infrastructure.Persistence.EctoSettingsRepository.search(
        "estudio"
      )

  defp ids, do: Enum.map(areas(), & &1["id"])

  test "AR2 an area created by the admin is usable at once: proposals go into it", %{admin: admin} do
    {:ok, _} =
      CreateArea.run(%{
        actor: admin,
        network: "estudio",
        area: %{"id" => "rules", "owner" => "role:partner", "policy" => %{"level" => "open"}}
      })

    assert %{status: :published} =
             WebHelpers.propose("estudio", "ana", "rules", "Scaffolding is inspected daily.")
  end

  test "AR2 the core's validator stops a bad policy before it is saved", %{admin: admin} do
    assert {:error, {:invalid_areas, [problem]}} =
             CreateArea.run(%{
               actor: admin,
               network: "estudio",
               area: %{
                 "id" => "bad",
                 "owner" => "role:partner",
                 "policy" => %{"level" => "secret"}
               }
             })

    assert problem =~ "level must be"
    assert ids() == ["projects"]
  end

  test "AR3 a policy change enters the history of the area and leaves published claims alone", %{
    admin: admin
  } do
    %{claim_id: claim} =
      WebHelpers.propose("estudio", "ana", "projects", "The site opens at 7:30.")

    {:ok, _} =
      UpdateArea.run(%{
        actor: admin,
        network: "estudio",
        area_id: "projects",
        changes: %{"policy" => %{"level" => "reviewed"}}
      })

    drain_all()

    {:ok, %{entries: entries}} =
      History.run(WebHelpers.deps("estudio"), "ana", %{area: "projects"})

    assert Enum.any?(entries, &(&1.summary =~ "area rules changed by"))

    assert {:ok, %{results: [%{id: ^claim, state: :active}]}} =
             Tejente.Knowledge.Search.Application.Search.run(WebHelpers.deps("estudio"), "ana", %{
               question: "The site opens at 7:30."
             })

    # from now on, the area is reviewed
    assert %{status: :queued} =
             WebHelpers.propose("estudio", "ana", "projects", "Another note about the site.")
  end

  test "AR4 an empty area is retired: removed from the settings, id reserved, and writes were blocked meanwhile",
       %{admin: admin} do
    {:ok, _} =
      CreateArea.run(%{
        actor: admin,
        network: "estudio",
        area: %{"id" => "roofs", "owner" => "role:partner", "policy" => %{"level" => "open"}}
      })

    {:ok, %{status: :retiring}} =
      RequestAreaRetirement.run(%{actor: admin, network: "estudio", area_id: "roofs"})

    # AR5: while it is retiring, nothing enters it
    assert {:error, %{code: :area_retiring}} =
             Tejente.Knowledge.Claims.Application.Propose.run(
               WebHelpers.deps("estudio"),
               "ana",
               Tejente.Knowledge.Test.Fixture.cmd(area: "roofs", text: "Roofs use EPDM.")
             )

    drain_all()
    assert ids() == ["projects"]
    assert settings().retired_area_ids == ["roofs"]

    assert {:error, :reserved_id} =
             CreateArea.run(%{
               actor: admin,
               network: "estudio",
               area: %{"id" => "roofs", "owner" => "role:partner"}
             })
  end

  test "AR6 an area with content is not retired: it reopens with the counts of what blocked it",
       %{admin: admin} do
    WebHelpers.propose("estudio", "ana", "projects", "The site opens at 7:30.")

    {:ok, _} =
      CreateArea.run(%{
        actor: admin,
        network: "estudio",
        area: %{"id" => "tmp", "owner" => "role:partner"}
      })

    {:ok, _} = RequestAreaRetirement.run(%{actor: admin, network: "estudio", area_id: "projects"})
    drain_all()

    projects = Enum.find(areas(), &(&1["id"] == "projects"))
    refute Map.has_key?(projects, "status")
    assert %{"claims" => 1} = projects["retirementRejection"]
    assert settings().retired_area_ids == []
    # reads and writes work again
    assert %{status: :published} =
             WebHelpers.propose("estudio", "ana", "projects", "Another note about the site.")
  end

  test "FM75 submissions that hold their data stop the retirement, and the page says how to remove them",
       %{conn: conn, admin: admin} do
    d = WebHelpers.deps("estudio")
    fields = [%{key: "name", label: "Name", type: :short_text, required: true}]
    cmd = %{request_id: "retire-form", area: "projects", name: "Visits", fields: fields}
    {:ok, %{form_id: form}} = Create.run(d, "ana", cmd)
    {:ok, _} = Publish.run(d, "ana", %{request_id: "retire-publish", id: form})

    {:ok, %{submission_id: sent}} =
      Submit.run(d, "ana", %{request_id: "retire-send", id: form, data: %{"name" => "Zyx"}})

    ask = %{actor: admin, network: "estudio", area_id: "projects"}

    # who loaded the network before the retirement began is refused during it (FM76)
    before = WebHelpers.deps("estudio")
    {:ok, _} = RequestAreaRetirement.run(ask)
    late = %{request_id: "retire-late", id: form, data: %{"name" => "Late"}}
    assert {:error, %{code: :area_retiring}} = Submit.run(before, "ana", late)

    drain_all()
    projects = Enum.find(areas(), &(&1["id"] == "projects"))
    assert %{"submissions" => 1, "claims" => 0} = projects["retirementRejection"]

    {:ok, _view, html} = live(conn, "/n/estudio/admin/areas/projects")
    assert html =~ "1 envío de formulario que conserva sus datos"
    assert html =~ "Quien decide en el área borra lo enviado por sus formularios"

    mark = %{request_id: "retire-delete", id: sent, mark: :delete}
    {:ok, _} = Mark.run(WebHelpers.deps("estudio"), "ana", mark)
    {:ok, _} = RequestAreaRetirement.run(ask)
    drain_all()
    assert settings().retired_area_ids == ["projects"]
  end
end
