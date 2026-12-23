defmodule TejenteWeb.SystemCheckLiveTest do
  # WB23: the system check after the onboarding and its tile on the menu of the instance.
  use TejenteWeb.Test.ConnCase, async: false

  alias TejenteWeb.Test.SetupFakes

  setup %{conn: conn} do
    SetupFakes.use!()
    mail = Application.get_env(:tejente_web, TejenteWeb.Mail)
    on_exit(fn -> put_mail(mail) end)
    put_mail(adapter: TejenteWeb.Test.MailCapture, notify: self(), public_url: "http://localhost")

    {conn, user} = log_in(put_req_header(conn, "accept-language", "en"), ["instance_admin"])
    %{conn: conn, user: user}
  end

  defp put_mail(nil), do: Application.delete_env(:tejente_web, TejenteWeb.Mail)
  defp put_mail(value), do: Application.put_env(:tejente_web, TejenteWeb.Mail, value)

  defp page(conn, answers) do
    SetupFakes.set([count: self()] ++ answers)
    {:ok, view, _} = live(conn, "/admin/system")
    render_async(view, 30_000)
    view
  end

  defp status(view, id) do
    html = view |> element("#check-#{id}") |> render()
    [_, status] = Regex.run(~r/data-status="([a-z]+)"/, html)
    status
  end

  defp statuses(view), do: Enum.map(~w(database vault ai mail url), &status(view, &1))

  defp tile(conn) do
    {:ok, view, _} = live(conn, "/admin")

    view
    |> element("#tile-system .cj-note")
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.text()
    |> String.split()
    |> Enum.join(" ")
  end

  test "WB23 the checks run when the page opens and on «Check again»", %{conn: conn} do
    view = page(conn, llm: :rejected_key)
    assert_received :check_ran
    assert statuses(view) == ~w(ok ok blocked ok warning)
    assert has_element?(view, "h1", "One thing to fix")
    assert view |> element("#check-ai") |> render() =~ "OpenRouter rejects the key"

    assert view |> element("#check-ai") |> render() =~
             "sudo tejente config set OPENROUTER_API_KEY"

    SetupFakes.set(count: self())
    view |> element("#system-recheck") |> render_click()
    render_async(view, 30_000)
    assert_received :check_ran
    assert statuses(view) == ~w(ok ok ok ok warning)
    assert has_element?(view, "h1", "All set to start")
    refute has_element?(view, "#setup-continue")
  end

  test "WB23 while it runs it says so and cannot be asked twice", %{conn: conn} do
    SetupFakes.set(hold: self())
    {:ok, view, _} = live(conn, "/admin/system")
    assert_receive {:checking, probe}, 30_000
    assert has_element?(view, "h1", "Checking the system")
    assert has_element?(view, "button#system-recheck[disabled]")
    SetupFakes.set([])
    send(probe, :go)
    render_async(view, 30_000)
    assert has_element?(view, "h1", "All set to start")
  end

  test "WB23 it has the header of the instance", %{conn: conn} do
    view = page(conn, [])
    assert has_element?(view, ~s(a#nav-menu[href="/admin"]))
    assert has_element?(view, "#net-section", "System check")
  end

  test "WB23 only who may create networks gets in", %{conn: conn} do
    for roles <- [["operator"], []] do
      {conn, _} = log_in(conn, roles)
      assert {:error, {:redirect, %{to: "/"}}} = live(conn, "/admin/system"), inspect(roles)
    end

    assert {:error, {:redirect, %{to: "/log-in"}}} = live(build_conn(), "/admin/system")

    {conn, _} = log_in(conn, ["operator"])
    {:ok, view, _} = live(conn, "/admin")
    refute has_element?(view, "#tile-system")
  end

  test "WB23 the tile says «Run the check» before a run, and its result after", %{conn: conn} do
    SetupFakes.set(count: self())
    assert tile(conn) == "Run the check"

    {:ok, view, _} = live(conn, "/admin")
    assert has_element?(view, ~s(#group-instance a#tile-system[href="/admin/system"]))
    # opening the menu runs nothing
    refute_receive :check_ran, 500

    # no https in the tests: the public address warns
    page(conn, [])
    assert tile(conn) == "! 1 needs attention"

    {:ok, view, _} = live(conn, "/admin")
    assert has_element?(view, "#tile-system.cj-tile-warn")

    page(conn, llm: :rejected_key)
    assert tile(conn) == "! 2 need attention"

    # a run that could not be made leaves nothing to say
    SetupFakes.set(database: :kill)
    {:ok, view, _} = live(conn, "/admin/system")
    render_async(view, 30_000)
    assert has_element?(view, "h1", "The system could not be checked")
    assert tile(conn) == "Run the check"
  end

  test "WB23 all in order says how many", %{conn: conn} do
    url = Application.get_env(:tejente_web, TejenteWeb.Endpoint)
    config = Keyword.put(url, :url, host: "tejente.example.com", scheme: "https", port: 443)
    TejenteWeb.Endpoint.config_change([{TejenteWeb.Endpoint, config}], [])
    on_exit(fn -> TejenteWeb.Endpoint.config_change([{TejenteWeb.Endpoint, url}], []) end)

    page(conn, [])
    assert tile(conn) == "✓ 5 of 5 in order"
  end

  test "WB23 a page closed half way still leaves its result", %{conn: conn} do
    SetupFakes.set(hold: self())
    {:ok, view, _} = live(conn, "/admin/system")
    assert_receive {:checking, probe}, 30_000

    Process.flag(:trap_exit, true)
    GenServer.stop(view.pid, :shutdown)
    SetupFakes.set([])
    send(probe, :go)
    wait_for_runner()

    assert tile(conn) == "! 1 needs attention"
  end

  # the run outlives its page: nothing left to wait on but the runner being idle, at most 30 s
  defp wait_for_runner(left \\ 1500) do
    cond do
      :sys.get_state(TejenteWeb.Setup.Runner) == nil -> :ok
      left == 0 -> flunk("the run did not end")
      true -> Process.sleep(20) && wait_for_runner(left - 1)
    end
  end

  test "WB23 the result is of the sign-in that ran it", %{conn: conn, user: user} do
    page(conn, [])

    {:ok, token} =
      Tejente.Accounts.Users.Application.LogIn.run(%{email: user.email, password: user.password})

    other =
      build_conn()
      |> put_req_header("accept-language", "en")
      |> Phoenix.ConnTest.init_test_session(%{"user_token" => token})

    assert tile(other) == "Run the check"
  end
end
