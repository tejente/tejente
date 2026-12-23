defmodule TejenteWeb.Onboarding.SetupGateTest do
  # ON3, ON4: who is taken to `/setup` and when.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Networks.Networks.Application.DeleteNetwork
  alias TejenteWeb.Test.{McpHelpers, SetupFakes}

  setup do
    SetupFakes.use!()
    :ok
  end

  defp sign_in(user) do
    post(build_conn(), "/log-in", %{
      "user" => %{"email" => user.email, "password" => user.password}
    })
  end

  test "ON3 with no network ever the instance account lands on /setup", %{conn: conn} do
    user = create_user(["instance_admin"])

    assert user |> sign_in() |> redirected_to() == "/setup"

    {conn, _} = {Plug.Test.init_test_session(conn, %{"user_token" => user.token}), user}
    assert conn |> get("/") |> redirected_to() == "/setup"
    assert {:error, {:live_redirect, %{to: "/setup"}}} = live(conn, "/networks")
    assert {:ok, _view, _html} = live(conn, "/setup")
  end

  test "ON3 once there was a network, even deleted, it lands on /admin/networks", %{conn: conn} do
    McpHelpers.create_network("estudio")
    McpHelpers.add_member("estudio", create_user(), "ana")
    user = create_user(["instance_admin"])

    assert user |> sign_in() |> redirected_to() == "/admin/networks"

    {:ok, _} = DeleteNetwork.run(%{actor: Tejente.Shared.Actor.system(), id: "estudio"})
    assert user |> sign_in() |> redirected_to() == "/admin/networks"

    conn = Plug.Test.init_test_session(conn, %{"user_token" => user.token})
    assert {:error, {:live_redirect, %{to: "/admin/networks"}}} = live(conn, "/setup")
  end

  test "ON13 a first network without anybody in it is still the onboarding", %{conn: conn} do
    McpHelpers.create_network("estudio")
    user = create_user(["instance_admin"])

    assert user |> sign_in() |> redirected_to() == "/setup"

    conn = Plug.Test.init_test_session(conn, %{"user_token" => user.token})
    assert {:ok, _view, html} = live(conn, "/setup")
    assert html =~ "estudio"
  end

  test "ON4 an instance account without networks never sees the empty picker", %{conn: conn} do
    McpHelpers.create_network("estudio")
    McpHelpers.add_member("estudio", create_user(), "ana")
    {conn, _user} = log_in(conn, ["instance_admin"])

    for path <- ["/networks", "/networks?todas=1"] do
      assert {:error, {:live_redirect, %{to: "/admin/networks"}}} = live(conn, path)
    end
  end

  test "ON3 no other account reaches /setup", %{conn: conn} do
    assert {:error, {:redirect, %{to: "/log-in"}}} = live(conn, "/setup")

    for roles <- [[], ["operator"]] do
      user = create_user(roles)
      assert user |> sign_in() |> redirected_to() == "/networks"

      conn = Plug.Test.init_test_session(build_conn(), %{"user_token" => user.token})
      assert {:error, {:redirect, %{to: "/"}}} = live(conn, "/setup")
    end
  end

  test "ON3 the account role admin may create networks and is taken there too" do
    assert ["admin"] |> create_user() |> sign_in() |> redirected_to() == "/setup"
  end

  test "ON4 an account that belongs to a network reaches it" do
    McpHelpers.create_network("estudio")
    user = create_user()
    McpHelpers.add_member("estudio", user, "ana")

    conn = sign_in(user)
    assert redirected_to(conn) == "/networks"
    assert {:error, {:live_redirect, %{to: "/n/estudio"}}} = live(recycle(conn), "/networks")
  end

  test "ON3 a pending invitation comes first" do
    user = create_user(["instance_admin"])

    conn =
      build_conn()
      |> Plug.Test.init_test_session(%{"invitation_token" => "abc"})
      |> post("/log-in", %{"user" => %{"email" => user.email, "password" => user.password}})

    assert redirected_to(conn) == "/invitations/abc"
  end
end
