defmodule TejenteWeb.NetScopeTest do
  # WB4: the network of a screen. Members get in as their actor in that network; anyone else is sent back.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Networks.Networks.Application.SuspendNetwork
  alias TejenteWeb.Test.McpHelpers

  defp user_in(conn, network, actor_id, roles) do
    {conn, user} = log_in(conn)
    McpHelpers.add_member(network, user, actor_id, roles)
    conn
  end

  test "WB4 a member enters the network as its actor in it and sees it named in the header", %{
    conn: conn
  } do
    net = McpHelpers.create_network("estudio")
    conn = user_in(conn, net, "ana", ["role:site-manager"])

    {:ok, _view, html} = live(conn, ~p"/n/estudio")
    assert html =~ "Red actual"
    assert html =~ "estudio"
    assert html =~ "▾"
    assert html =~ "ana: ajustes de la cuenta"
    assert html =~ ~s(data-network="estudio")
  end

  test "MB1 the scope knows whether the member administers the network", %{conn: conn} do
    net = McpHelpers.create_network("estudio")
    {conn, user} = log_in(conn)
    McpHelpers.add_member(net, user, "ana", [], true)
    {plain, other} = log_in(build_conn())
    McpHelpers.add_member(net, other, "luis", [])

    {:ok, view, _} = live(conn, ~p"/n/estudio")
    assert :sys.get_state(view.pid).socket.assigns.admin

    {:ok, view, _} = live(plain, ~p"/n/estudio")
    refute :sys.get_state(view.pid).socket.assigns.admin
  end

  test "WB4 someone who is not a member, or a network that does not exist, goes back to the picker",
       %{conn: conn} do
    McpHelpers.create_network("estudio")
    {conn, _user} = log_in(conn)

    assert {:error,
            {:redirect, %{to: "/networks", flash: %{"error" => "No encuentras esa red."}}}} =
             live(conn, ~p"/n/estudio")

    assert {:error, {:redirect, %{to: "/networks"}}} = live(conn, ~p"/n/nope")
  end

  test "WB4 nobody logged in is sent to log in", %{conn: conn} do
    McpHelpers.create_network("estudio")
    assert {:error, {:redirect, %{to: "/log-in"}}} = live(conn, ~p"/n/estudio")
  end

  test "WB4 a suspended network opens read-only with the banner", %{conn: conn} do
    net = McpHelpers.create_network("estudio")
    conn = user_in(conn, net, "ana", [])
    {:ok, _} = SuspendNetwork.run(%{actor: Tejente.Shared.Actor.system(), id: "estudio"})

    {:ok, _view, html} = live(conn, ~p"/n/estudio")
    assert html =~ "suspendida"
    assert html =~ "puedes leer, pero no proponer"
  end

  test "SPRINT-030 a connected member is told in the screen when their role expires", %{
    conn: conn
  } do
    net = McpHelpers.create_network("estudio")
    {conn, user} = log_in(conn)
    McpHelpers.add_member(net, user, "luis", ["role:reader"])

    {:ok, view, _html} = live(conn, ~p"/n/estudio")

    event = %Tejente.NetworksContracts.RoleExpired{
      network_id: net,
      role_id: "role:reader",
      actor_id: "luis"
    }

    send(view.pid, {:domain_event, event})
    html = render(view)
    assert html =~ "role:reader"
    assert html =~ "caducado"
  end

  test "PF3 notices of the network that arrive together refresh the screen once", %{conn: conn} do
    net = McpHelpers.create_network("estudio")
    {:ok, view, _html} = conn |> user_in(net, "ana", []) |> live(~p"/n/estudio")
    count_queries_of(view.pid)

    one = queries_after(view, [{:network_changed, net}])
    assert one > 0

    assert queries_after(view, List.duplicate({:network_changed, net}, 5)) == one
    # a later notice refreshes again
    assert queries_after(view, [{:network_changed, net}]) == one
  end

  # The screen finds all the messages waiting, as when they arrive while it is busy.
  defp queries_after(view, messages) do
    :sys.suspend(view.pid)
    Enum.each(messages, &send(view.pid, &1))
    :sys.resume(view.pid)
    render(view)
    drain_queries(0)
  end

  defp drain_queries(n) do
    receive do
      :query_of_the_screen -> drain_queries(n + 1)
    after
      0 -> n
    end
  end

  defp count_queries_of(screen) do
    test = self()
    event = Tejente.Knowledge.Shared.Infrastructure.Repo.config()[:telemetry_prefix] ++ [:query]
    id = "net-scope-#{inspect(test)}"

    :telemetry.attach(
      id,
      event,
      fn _event, _measures, _meta, _config ->
        if self() == screen, do: send(test, :query_of_the_screen)
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(id) end)
  end

  test "UX1 the network name leads to the list of the user's networks", %{conn: conn} do
    a = McpHelpers.create_network("estudio")
    b = McpHelpers.create_network("obras")
    {conn, user} = log_in(conn)
    McpHelpers.add_member(a, user, "ana", [])
    McpHelpers.add_member(b, user, "ana-consulta", [])

    {:ok, view, _html} = live(conn, ~p"/n/estudio")

    {:ok, _list, html} =
      view |> element("#net-name") |> render_click() |> follow_redirect(conn)

    assert html =~ "estudio"
    assert html =~ "obras"
  end
end
