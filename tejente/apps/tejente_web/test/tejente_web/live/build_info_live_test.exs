defmodule TejenteWeb.BuildInfoLiveTest do
  # SPRINT-047: the signed-in user sees in the panel the version, build number and commit the app
  # was built with, and only the version when there is no build information.
  use TejenteWeb.Test.ConnCase, async: false

  alias TejenteWeb.BuildInfo

  @commit "0123456789abcdef0123456789abcdef01234567"

  setup %{conn: conn} do
    previous = Application.get_env(:tejente_web, :build)
    on_exit(fn -> restore(previous) end)
    {conn, _user} = log_in(conn)
    %{conn: conn}
  end

  defp restore(nil), do: Application.delete_env(:tejente_web, :build)
  defp restore(value), do: Application.put_env(:tejente_web, :build, value)

  test "the account screen shows version, build number and commit of the running build", %{
    conn: conn
  } do
    Application.put_env(:tejente_web, :build, build_number: "123", commit: @commit)

    {:ok, view, _html} = live(conn, "/settings")

    assert has_element?(view, "#build-info #build-version", "#{BuildInfo.version()}+build.123")
    assert has_element?(view, "#build-info #build-number", "123")
    assert has_element?(view, "#build-info #build-commit", "0123456")
    assert has_element?(view, ~s(#build-info #build-commit[title="#{@commit}"]))
  end

  test "without build information only the plain version is shown", %{conn: conn} do
    Application.delete_env(:tejente_web, :build)

    {:ok, view, _html} = live(conn, "/settings")

    assert has_element?(view, "#build-info #build-version", BuildInfo.version())
    refute has_element?(view, "#build-number")
    refute has_element?(view, "#build-commit")
  end

  test "a short commit is shown as it is, and a commit with no build number is still shown", %{
    conn: conn
  } do
    Application.put_env(:tejente_web, :build, commit: "abc1234")

    {:ok, view, _html} = live(conn, "/settings")

    assert has_element?(view, "#build-info #build-version", BuildInfo.version())
    assert has_element?(view, "#build-info #build-commit", "abc1234")
    refute has_element?(view, "#build-number")
  end
end
