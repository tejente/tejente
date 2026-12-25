defmodule TejenteWeb.RegistrationLiveTest do
  # OR1, OR2, OR4: Settings > Registration of the instance.
  use TejenteWeb.Test.ConnCase, async: false

  import TejenteWeb.Test.OpenRegistrationHelpers

  alias TejenteWeb.OpenRegistration

  @path "/admin/settings/registration"

  test "OR1 only an instance account gets there, by its tile", %{conn: conn} do
    {person, _} = log_in(build_conn())
    assert {:error, {:redirect, %{to: "/"}}} = live(person, @path)

    {conn, _} = log_in(conn, ["instance_admin"])
    {:ok, grid, _} = live(conn, "/admin/settings")
    assert has_element?(grid, ~s(#tile-registration[href="#{@path}"]))
  end

  test "OR2 what is missing is said, and it cannot be opened", %{conn: conn} do
    {conn, _} = log_in(conn, ["instance_admin"])
    put_web(TejenteWeb.Mail, adapter: TejenteWeb.Mail.None, public_url: "http://localhost")
    {:ok, view, _} = live(conn, @path)
    assert has_element?(view, "#registration-missing", "no tiene correo")
    assert has_element?(view, "#registration-missing", "textos legales")

    assert has_element?(
             view,
             ~s(#registration-missing a#publish-legal[href="/admin/settings/legal"])
           )

    assert has_element?(view, "#open-registration[disabled]")

    # the server decides, whatever the button says
    render_click(view, "open")
    assert has_element?(view, "#registration-error")
    assert OpenRegistration.state() == :closed
  end

  test "OR2 it opens after the first publication of the legal texts, not before", %{conn: conn} do
    conditions([:legal])
    {conn, _} = log_in(conn, ["instance_admin"])
    {:ok, view, _} = live(conn, @path)
    assert has_element?(view, "#open-registration[disabled]")
    render_click(view, "open")
    assert OpenRegistration.state() == :closed

    publish()
    {:ok, view, _} = live(conn, @path)
    refute has_element?(view, "#publish-legal")
    view |> element("#open-registration") |> render_click()
    assert OpenRegistration.state() == :open
  end

  test "OR1 OR4 it is opened, its limits change and it is closed", %{conn: conn} do
    conditions()
    {conn, _} = log_in(conn, ["instance_admin"])
    {:ok, view, _} = live(conn, @path)
    assert has_element?(view, "#registration-networks", "0 de 50")
    view |> element("#open-registration") |> render_click()
    assert OpenRegistration.state() == :open

    limits = fn values ->
      view |> form("#registration-limits", limits: values) |> render_submit()
    end

    assert limits.(%{max_networks: "0"}) =~ "de 1 a 10"
    assert limits.(%{max_networks: "x"}) =~ "de 1 a 10"
    assert limits.(%{storage_mb: "0"}) =~ "de 1 a 1"
    assert limits.(%{days: "-1"}) =~ "de 0 a 3"
    limits.(%{max_networks: "7", invitations_per_day: "3", storage_mb: "40", days: "30"})
    assert has_element?(view, ~s(#limits_days[value="30"]))
    assert OpenRegistration.days() == 30
    assert has_element?(view, ~s(#limits_storage_mb[value="40"]))
    assert has_element?(view, "#registration-networks", "0 de 7")

    # stopped, not closed: what it needs went away
    put_web(TejenteWeb.Mail, adapter: TejenteWeb.Mail.None, public_url: "http://localhost")
    {:ok, stopped, _} = live(conn, @path)
    assert has_element?(stopped, "#registration-state", "falta algo")

    view |> element("#close-registration") |> render_click()
    assert has_element?(view, "#open-registration")
    assert OpenRegistration.state() == :closed
  end
end
