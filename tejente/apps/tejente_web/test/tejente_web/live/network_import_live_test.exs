defmodule TejenteWeb.NetworkImportLiveTest do
  # NI16, NI17 (SPRINT-182): «Import network», of the instance account. What a server would do is written
  # straight on the job: the import itself is tested in `network_import_test.exs`.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Accounts.Users.Application.RevokeRole
  alias Tejente.Networks.Memberships.Application.CreateInvitation
  alias Tejente.Networks.Networks.Infrastructure.Persistence.EctoNetworkImportStore, as: Jobs
  alias TejenteWeb.{Mail, NetworkImports}
  alias TejenteWeb.Test.{McpHelpers, WebHelpers}

  @path "/admin/networks/import"

  setup %{conn: conn} do
    WebHelpers.with_vault()
    previous = Application.get_env(:tejente_web, Mail)
    Application.delete_env(:tejente_web, Mail)
    on_exit(fn -> if previous, do: Application.put_env(:tejente_web, Mail, previous) end)

    {conn, instance} = log_in(conn, ["instance_admin"])
    %{conn: put_req_header(conn, "accept-language", "en"), instance: instance}
  end

  defp job!(instance, changes \\ %{}) do
    {:ok, job} =
      NetworkImports.start(instance.actor, %{
        request_id: "req-#{System.unique_integer([:positive])}",
        size: 3
      })

    :ok = Jobs.update(struct!(job, changes))
    Jobs.get(job.id)
  end

  defp row(job), do: "#import-#{job.id}"

  defp tick(view) do
    send(view.pid, :poll)
    render(view)
  end

  test "NI16 the list of networks leads to it, and the configuration download says what it is", %{
    conn: conn
  } do
    McpHelpers.create_network("estudio", [])
    {:ok, view, _} = live(conn, "/admin/networks")
    assert has_element?(view, "a#import-network[href='#{@path}']", "Import network")

    assert has_element?(
             view,
             "a[href='/admin/networks/estudio/export']",
             "Download configuration (network.json)"
           )
  end

  test "NI16 it says before uploading what to trust, the size it takes and that a suspended one comes active",
       %{conn: conn} do
    {:ok, view, html} = live(conn, @path)

    assert html =~ "somebody you trust"
    assert html =~ "instructions for agents"
    assert html =~ "Up to 5 GB"
    assert html =~ "A suspended network arrives active"
    assert has_element?(view, "h1", "Import network")
    assert has_element?(view, "form#import-upload[phx-hook=NetworkImport][phx-update=ignore]")
    assert has_element?(view, "label[for=import-file]")
    assert has_element?(view, "label[for=import-email]")
    assert has_element?(view, "label[for=import-address]")
    assert has_element?(view, "#import-upload[data-taken=false]")
    assert has_element?(view, "#import-upload [role=status][aria-live=polite]")
    assert has_element?(view, "#import-upload progress[aria-label]")

    for id <- ~w(import-file import-email import-address) do
      assert has_element?(view, "#import-upload ##{id}-error[role=alert]")
    end
  end

  test "NI16 only the instance account, checked again on each event and each refresh", %{
    conn: conn,
    instance: instance
  } do
    McpHelpers.create_network("importers", [])
    {admin_conn, admin} = log_in(build_conn())
    McpHelpers.add_member("importers", admin, "ana", [], true)
    assert {:error, {:redirect, %{to: "/"}}} = live(admin_conn, @path)
    assert {:error, {:redirect, %{to: "/log-in"}}} = live(build_conn(), @path)

    job = job!(instance)
    {:ok, view, _} = live(conn, @path)
    {:ok, other, _} = live(conn, @path)

    :ok =
      RevokeRole.run(%{
        user_id: instance.id,
        role: "instance_admin",
        actor: Tejente.Shared.Actor.system()
      })

    assert {:error, {:redirect, %{to: "/"}}} =
             view |> element("#{row(job)} button", "Cancel") |> render_click()

    assert Jobs.get(job.id).state == :uploading

    send(other.pid, :poll)
    assert_redirect(other, "/")
  end

  test "NI17 each one says where it is, and one not begun is cancelled", %{
    conn: conn,
    instance: instance
  } do
    job = job!(instance)
    {:ok, view, html} = live(conn, @path)
    assert html =~ "Waiting for the file"

    :ok = Jobs.update(%{job | state: :queued, email: "ana@example.com"})
    assert tick(view) =~ "Waiting for the server"
    assert has_element?(view, row(job), "ana@example.com")

    view |> element("#{row(job)} button", "Cancel") |> render_click()
    assert Jobs.get(job.id).state == :cancelled
    assert render(view) =~ "Cancelled"
  end

  test "NI17 a cancel that comes late shows the refusal as it is", %{
    conn: conn,
    instance: instance
  } do
    job = job!(instance, %{state: :queued})
    {:ok, view, _} = live(conn, @path)
    :ok = Jobs.update(%{job | state: :running})

    assert view |> element("#{row(job)} button", "Cancel") |> render_click() =~
             "already being imported and cannot be cancelled"

    assert Jobs.get(job.id).state == :running
    refute has_element?(view, "#{row(job)} button", "Cancel")
  end

  test "NI17 each failure says what happened and what to do, with no sentence of its own shown",
       %{
         conn: conn,
         instance: instance
       } do
    wrong =
      job!(instance, %{
        state: :failed,
        failure: "invalid_package",
        detail: "<b>x</b>" <> String.duplicate("d", 480)
      })

    gone = job!(instance, %{state: :failed, failure: "network_deleted"})
    {:ok, view, html} = live(conn, @path)

    assert html =~ "not a package that can be imported"
    assert html =~ "Export it again"
    # a sentence with no translation is not shown: it stays on the job for whoever runs the server
    refute html =~ "ddddd"
    assert has_element?(view, "#{row(gone)}", "It cannot be recovered from here")
    refute has_element?(view, "#{row(gone)} button")
    refute has_element?(view, "#{row(wrong)} button")
    assert has_element?(view, "#import-upload[data-taken=false]")
  end

  test "NI17 another address is asked for only when the one of the package is taken", %{
    conn: conn,
    instance: instance
  } do
    job!(instance, %{state: :failed, failure: "network_id_taken"})
    {:ok, view, html} = live(conn, @path)
    assert html =~ "already used"
    assert has_element?(view, "#import-upload[data-taken=true]")
  end

  test "NI17 without mail the link of the invitation is shown once, when asked", %{
    conn: conn,
    instance: instance
  } do
    McpHelpers.create_network("nomail", [])
    McpHelpers.seed_roles("nomail", ["role:admin"])

    # the invitation the import leaves, as the instance account makes it (AUTH22)
    {:ok, _} =
      CreateInvitation.run(%{
        actor: instance.actor,
        network: "nomail",
        email: "ana@example.com",
        actor_id: "ana",
        kind: :person,
        roles: ["role:admin"],
        admin: true
      })

    job =
      job!(instance, %{
        state: :done,
        network_id: "nomail",
        email: "ana@example.com",
        administrator: "ana"
      })

    {:ok, view, html} = live(conn, @path)
    assert html =~ "Mail is not configured here"

    html =
      view |> element("#{row(job)} button", "Invite the administrator again") |> render_click()

    assert html =~ "Invitation link (shown once)"
    # of which network it is, and gone once another file is sent
    assert has_element?(view, "#invited", "nomail")
    assert [_] = Regex.run(~r/id="invited_link"[^>]*value="[^"]*\/invitations\/[^"]+"/, html)
    render_hook(view, "sent", %{})
    refute has_element?(view, "#invited_link")
    {:ok, _, again} = live(conn, @path)
    refute again =~ "invited_link"
  end

  test "NI17 an indexing given up is tried again", %{conn: conn, instance: instance} do
    McpHelpers.create_network("indexed", [])

    job =
      job!(instance, %{state: :done, network_id: "indexed", detail: "indexing_failed"})

    {:ok, view, html} = live(conn, @path)
    assert html =~ "search could not be built"
    view |> element("#{row(job)} button", "Build the search again") |> render_click()
    assert Jobs.get(job.id).state == :activated
    assert render(view) =~ "Building the search"
  end

  test "NI16 the regions that speak are there before they have anything to say", %{conn: conn} do
    {:ok, view, _} = live(conn, @path)
    assert has_element?(view, "#import-messages[aria-live=polite]")
    assert has_element?(view, "#invited-region[aria-live=polite]")
    assert has_element?(view, "#imports-region[aria-live=polite]")
    assert has_element?(view, "#import-upload[data-expired*='sign in']")
  end

  test "NI17 the script is told which imports are over, so that it stops saying they go on", %{
    conn: conn,
    instance: instance
  } do
    job = job!(instance, %{state: :queued})
    {:ok, view, _} = live(conn, @path)
    assert has_element?(view, "#import-upload[data-ended='']")

    :ok = Jobs.update(%{job | state: :failed, failure: "error"})
    tick(view)
    assert has_element?(view, "#import-upload[data-ended='#{job.id}']")
  end

  test "NI17 the detail of a refused package is words, not a term", %{
    conn: conn,
    instance: instance
  } do
    job!(instance, %{
      state: :failed,
      failure: "invalid_package",
      detail: "bad_line data/knowledge.skill_versions.jsonl"
    })

    {:ok, _, html} = live(conn, @path)
    assert html =~ "data/knowledge.skill_versions.jsonl: a line of it cannot be read"
    refute html =~ "bad_line"
  end

  test "NI17 what the checks and the writing refuse is shown translated", %{
    conn: conn,
    instance: instance
  } do
    for {detail, shown} <- [
          {"knowledge.cases.work names something, which the package has not",
           "knowledge.cases.work: it names something the package has not"},
          {"knowledge.claims gives an id twice", "knowledge.claims: an identifier is repeated"},
          {"a row names a content, which the package has not",
           "a file the package names is missing"},
          {"a content could not be stored: unavailable", "a file could not be stored"},
          {"knowledge.claims: unavailable", "knowledge.claims: it could not be written"},
          {"the data of a row of knowledge.cases holds an unknown value",
           "knowledge.cases: one of its rows is not right"},
          {"File.Error", "Detail: File.Error"}
        ] do
      job = job!(instance, %{state: :failed, failure: "invalid_package", detail: detail})
      {:ok, view, _} = live(conn, @path)
      assert has_element?(view, row(job), shown), detail
    end
  end
end
