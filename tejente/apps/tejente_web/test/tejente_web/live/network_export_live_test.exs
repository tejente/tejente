defmodule TejenteWeb.NetworkExportLiveTest do
  # NX16-NX18 (SPRINT-182): «Export network», in the settings of a network, for its administrators. What a
  # server would do is done straight on the store: the export itself is tested in `network_export_test.exs`.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Accounts.Users.Application.FindActorBySessionToken
  alias Tejente.Knowledge.Exports.Infrastructure.EctoExportStore
  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Networks.Memberships.Application.SetNetworkAdmin
  alias TejenteWeb.Composition
  alias TejenteWeb.Test.McpHelpers

  @network "export-screen"

  setup %{conn: conn} do
    previous = Application.get_env(:tejente_web, Composition, [])
    Application.put_env(:tejente_web, Composition, Keyword.put(previous, :exports_off, false))
    on_exit(fn -> Application.put_env(:tejente_web, Composition, previous) end)

    McpHelpers.create_network(@network, [])
    {admin_conn, admin} = log_in(conn)
    McpHelpers.add_member(@network, admin, "ana", [], true)
    {member_conn, member} = log_in(build_conn())
    McpHelpers.add_member(@network, member, "luis", [])

    %{
      conn: english(admin_conn),
      admin: admin,
      member_conn: english(member_conn),
      member: member
    }
  end

  defp english(conn), do: put_req_header(conn, "accept-language", "en")

  defp scope, do: Scope.new(@network)
  defp path, do: "/n/#{@network}/settings/export"
  defp exports, do: EctoExportStore.list(scope())

  defp ask(view, password \\ "", confirmation \\ nil) do
    view
    |> form("#export-form",
      export: %{password: password, password_confirmation: confirmation || password}
    )
    |> render_submit()
  end

  defp open!(conn) do
    {:ok, view, html} = live(conn, path())
    {view, html}
  end

  defp claimed! do
    [%{id: id} | _] = exports()
    {:ok, _} = EctoExportStore.claim(scope(), id, "server", 600)
    id
  end

  defp ready!(size \\ 1_572_864) do
    id = claimed!()
    now = DateTime.utc_now()

    {:ok, _} =
      EctoExportStore.finish(scope(), id, "server", %{
        ref: "vault_" <> String.duplicate("a", 64),
        size: size,
        ready_at: now,
        expires_at: DateTime.add(now, 7 * 86_400)
      })

    id
  end

  defp failed!(failure, detail) do
    id = claimed!()
    expires = DateTime.add(DateTime.utc_now(), 7 * 86_400)
    true = EctoExportStore.fail(scope(), id, "server", failure, detail, expires)
    id
  end

  defp tick(view) do
    send(view.pid, :poll)
    render(view)
  end

  test "NX16 the settings of the network lead to it, and it says what an export holds", %{
    conn: conn
  } do
    {:ok, settings, _} = live(conn, "/n/#{@network}/settings")
    assert has_element?(settings, "a#tile-export[href='#{path()}']")

    {view, html} = open!(conn)
    assert html =~ "also what you cannot see"
    assert html =~ "The other administrators are told"
    assert html =~ "seven days"
    assert has_element?(view, "h1", "Export network")
    assert has_element?(view, "#export-request[phx-disable-with]")
  end

  test "NX16 who is not an administrator sees no section and its address refuses", %{
    member_conn: member_conn
  } do
    assert {:error, {:redirect, %{to: "/n/" <> @network}}} = live(member_conn, path())

    {instance_conn, _} = log_in(build_conn(), ["instance_admin"])
    assert {:error, {:redirect, %{to: "/networks"}}} = live(instance_conn, path())

    assert {:error, {:redirect, %{to: "/log-in"}}} = live(build_conn(), path())
  end

  test "NX16 an administrator demoted with the page open asks for nothing and is sent away", %{
    conn: conn,
    admin: admin,
    member: member
  } do
    {view, _} = open!(conn)
    # another administrator takes it away from the one looking at the page
    promote("luis", true, admin)
    promote("ana", false, member)

    assert {:error, {:redirect, %{to: "/n/" <> @network}}} =
             ask(view)

    assert exports() == []
  end

  defp promote(actor_id, admin?, by) do
    {:ok, actor} = FindActorBySessionToken.run(%{token: by.token})
    input = %{actor: actor, network: @network, actor_id: actor_id, admin: admin?}
    assert SetNetworkAdmin.run(input) in [:ok] or match?({:ok, _}, SetNetworkAdmin.run(input))
  end

  test "NX17 it announces the progress, keeps it after leaving and does not ask twice", %{
    conn: conn
  } do
    {view, _} = open!(conn)
    html = ask(view)

    assert html =~ "Waiting for the server"
    assert has_element?(view, "#export-progress[role=status][aria-live=polite]")
    refute has_element?(view, "#export-request")
    # a second click that was already on its way asks for nothing more
    render_click(view, "request", %{})
    assert [%{state: :preparing}] = exports()

    id = claimed!()

    true =
      EctoExportStore.renew(scope(), id, "server", 600, %{
        "step" => "files",
        "done" => 3,
        "total" => 8
      })

    assert tick(view) =~ "Copying the files: 3 of 8"
    assert has_element?(view, "#export-progress progress[value='3'][max='8']")

    # leaving the page and coming back
    {_, html} = open!(conn)
    assert html =~ "Copying the files: 3 of 8"
  end

  test "NX17 a ready one says its size and when it is removed, is downloaded and removed", %{
    conn: conn
  } do
    {view, _} = open!(conn)
    ask(view)
    id = ready!()
    html = tick(view)

    assert html =~ "1.5 MB"
    assert html =~ TejenteWeb.Format.date(DateTime.add(DateTime.utc_now(), 7 * 86_400))
    assert has_element?(view, "a#export-download[href='/n/#{@network}/exports/#{id}/download']")
    assert has_element?(view, "#export-request", "Make another")
    assert has_element?(view, "#export-remove[data-confirm]")

    assert view |> element("#export-remove") |> render_click() =~ "Export removed"
    refute has_element?(view, "#export-download")
    assert exports() == []
  end

  test "NX18 a failed one says why and what to do, with the detail escaped and cut", %{conn: conn} do
    {view, _} = open!(conn)
    ask(view)
    failed!("file_unreadable", "<script>x</script>" <> String.duplicate("d", 900))
    html = tick(view)

    assert html =~ "A document could not be read"
    assert html =~ "&lt;script&gt;x&lt;/script&gt;"
    refute html =~ "<script>x</script>"
    refute html =~ String.duplicate("d", 400)
    assert has_element?(view, "#export-failed[role=alert]")
    assert has_element?(view, "#export-request")
  end

  test "NX18 a failure and a ready one before it are both shown", %{conn: conn} do
    {view, _} = open!(conn)
    ask(view)
    id = ready!()
    tick(view)
    ask(view)
    failed!("no_space", "the server has no room to keep it")
    html = tick(view)

    assert html =~ "no room"
    assert has_element?(view, "a#export-download[href='/n/#{@network}/exports/#{id}/download']")
  end

  test "NX18 a server that prepares none says so and asks for nothing", %{conn: conn} do
    previous = Application.get_env(:tejente_web, Composition, [])
    Application.put_env(:tejente_web, Composition, Keyword.put(previous, :exports_off, true))

    {view, html} = open!(conn)
    assert html =~ "TEJENTE_JOBS_INTERVAL"
    refute has_element?(view, "#export-request")
    assert render_click(view, "request", %{}) =~ "TEJENTE_JOBS_INTERVAL"
    assert exports() == []
  end

  test "NX21 without the script the form posts, and the password reaches no address nor log", %{
    conn: conn
  } do
    {:ok, view, _} = live(conn, path())
    assert has_element?(view, "form#export-form[method=post]")

    level = Logger.level()
    Logger.configure(level: :debug)
    on_exit(fn -> Logger.configure(level: level) end)

    log =
      ExUnit.CaptureLog.capture_log([level: :debug], fn ->
        posted =
          post(conn, path(), %{
            "export" => %{
              "password" => "nutria without script",
              "password_confirmation" => "nutria without script"
            }
          })

        assert redirected_to(posted, 303) == path()
        refute posted.resp_body =~ "nutria"
      end)

    refute log =~ "nutria"
  end

  test "NX19 it offers an optional password, twice, and says nobody can recover it", %{conn: conn} do
    {view, html} = open!(conn)
    assert has_element?(view, "#export-password[type=password][autocomplete=new-password]")
    assert has_element?(view, "#export-password-confirmation[type=password]")
    assert has_element?(view, "label[for=export-password]")
    assert html =~ "nobody can open the file, not even Tejente"
    assert html =~ "at least 12 characters"
    assert has_element?(view, "#export-messages[aria-live=polite]")
  end

  test "NX19 two that differ or a short one ask for nothing, with the error at its field", %{
    conn: conn
  } do
    {view, _} = open!(conn)

    html = ask(view, "a password long enough", "another one long enough")
    assert html =~ "The two passwords are not the same"

    assert has_element?(
             view,
             "#export-password-confirmation[aria-invalid][aria-describedby~=export-password-confirmation-error]"
           )

    assert_push_event(view, "focus", %{id: "export-password-confirmation"})
    refute html =~ "long enough"

    html = ask(view, "short pass")
    assert html =~ "Use at least 12 characters"
    assert has_element?(view, "#export-password[aria-invalid]")
    assert_push_event(view, "focus", %{id: "export-password"})
    refute html =~ "short pass"

    assert ask(view, "", "only the second one") =~ "The two passwords are not the same"
    assert exports() == []
  end

  test "NX21 with a password it says it is protected and never sends it back", %{conn: conn} do
    {view, _} = open!(conn)
    html = ask(view, "a password long enough")

    refute html =~ "a password long enough"
    assert html =~ "with a password"
    assert [%{state: :preparing, protection: %{"key" => _}}] = exports()
    refute inspect(exports()) =~ "protection"
    refute inspect(:sys.get_state(view.pid).socket.assigns) =~ "a password long enough"

    ready!()
    html = tick(view)
    assert html =~ "Protected with a password"
    assert [%{protection: protection}] = exports()
    refute Map.has_key?(protection, "key")
  end

  test "NX22 a password given while another export is prepared is said not to be used", %{
    conn: conn
  } do
    {view, _} = open!(conn)
    {other, _} = open!(conn)
    ask(view)
    html = render_submit(other, "request", %{"export" => two("a password long enough")})

    assert html =~ "your password was not used"
    assert [%{protection: nil}] = exports()
  end

  defp two(password), do: %{"password" => password, "password_confirmation" => password}

  test "NX16 it is in Spanish as «Exportar red»", %{conn: conn} do
    {:ok, _view, html} = conn |> put_req_header("accept-language", "es") |> live(path())
    assert html =~ "Exportar red"
  end
end
