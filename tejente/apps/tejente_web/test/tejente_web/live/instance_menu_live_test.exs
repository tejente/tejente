defmodule TejenteWeb.InstanceMenuLiveTest do
  # WB20: the grid menu of the platform accounts.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Accounts.Users.Application.RevokeRole
  alias TejenteWeb.Test.McpHelpers

  # the test environment speaks Spanish by default
  setup %{conn: conn}, do: %{conn: put_req_header(conn, "accept-language", "en")}

  @tiles ~w(networks ai-costs outbox settings)

  defp tiles(view), do: Enum.filter(@tiles, &has_element?(view, "a#tile-#{&1}"))

  test "WB20 each tile appears only with its permission", %{conn: conn} do
    for {roles, expected} <- [
          {["instance_admin"], ~w(networks ai-costs settings)},
          {["admin"], @tiles},
          {["operator"], ~w(outbox)},
          {["instance_admin", "operator"], @tiles}
        ] do
      {conn, _} = log_in(conn, roles)
      {:ok, view, _} = live(conn, "/admin")
      assert tiles(view) == expected, "roles #{inspect(roles)}"
    end
  end

  test "WB20 the groups, the addresses and the line about the account", %{conn: conn} do
    {conn, user} = log_in(conn, ["instance_admin", "operator"])
    {:ok, view, html} = live(conn, "/admin")

    [name | _] = String.split(user.email, "@")
    assert html =~ "Good morning, #{name}"

    for {tile, path} <- [
          {"networks", "/admin/networks"},
          {"ai-costs", "/admin/ai-costs"},
          {"outbox", "/outbox"}
        ] do
      assert has_element?(view, ~s(#group-instance a#tile-#{tile}[href="#{path}"]))
    end

    assert has_element?(view, ~s(#group-settings a#tile-settings[href="/admin/settings"]))
    assert html =~ "This account is not a member of any network"
  end

  test "WB20 the header: brand, instance and host, grid icon, language and account", %{
    conn: conn
  } do
    {conn, _} = log_in(conn, ["instance_admin"])
    {:ok, view, _} = live(conn, "/admin")

    host = TejenteWeb.Setup.host()
    assert has_element?(view, "#instance-name", "Instance")
    assert has_element?(view, "#instance-name", host)
    refute has_element?(view, "a#instance-name")
    refute has_element?(view, "#net-name")
    assert has_element?(view, ~s(a#nav-menu[href="/admin"][aria-current="page"]))
    refute has_element?(view, "#net-section")
    assert has_element?(view, "#lang-button")
    assert has_element?(view, ~s(a#account[href="/settings"]), "Instance administration")
  end

  test "WB20 inside a section the header names it and the grid icon goes back", %{conn: conn} do
    {conn, _} = log_in(conn, ["instance_admin", "operator"])

    for {path, section} <- [
          {"/admin/networks", "Networks"},
          {"/admin/ai-costs", "AI costs"},
          {"/outbox", "Event delivery"},
          {"/admin/settings", "Settings"},
          {"/admin/settings/email", "E-mail"}
        ] do
      {:ok, view, _} = live(conn, path)
      assert has_element?(view, ~s(a#nav-menu[href="/admin"])), path
      refute has_element?(view, ~s(a#nav-menu[aria-current="page"])), path
      assert has_element?(view, "#net-section", section), path

      assert has_element?(view, ~s(#lang-form input[name="return_to"][value="#{path}"])),
             path
    end
  end

  test "WB20 the account says what it is by what it holds", %{conn: conn} do
    for {roles, label} <- [
          {["instance_admin"], "Instance administration"},
          {["admin"], "Instance administration"},
          {["instance_admin", "operator"], "Instance administration"},
          {["operator"], "Operations"}
        ] do
      {conn, _} = log_in(conn, roles)
      {:ok, view, _} = live(conn, "/admin")
      assert has_element?(view, "a#account .cj-account-role", label), inspect(roles)
    end

    {conn, _} = log_in(conn, ["operator"])
    {:ok, view, _} = live(delete_req_header(conn, "accept-language"), "/outbox")
    assert has_element?(view, "a#account .cj-account-role", "Operación")
  end

  test "WB20 the account page leads back to the menu", %{conn: conn} do
    for roles <- [["operator"], ["instance_admin"]] do
      {conn, _} = log_in(conn, roles)
      {:ok, view, _} = live(conn, "/settings")
      assert has_element?(view, ~s(#instance-admin a[href="/admin"]), "Instance menu")
    end

    {conn, _} = log_in(conn)
    {:ok, view, _} = live(conn, "/settings")
    refute has_element?(view, ~s(a[href="/admin"]))
  end

  test "WB20 OR1 LT9 the settings grid has three tiles, E-mail, Registration and Legal texts", %{
    conn: conn
  } do
    {conn, _} = log_in(conn, ["instance_admin"])
    {:ok, view, _} = live(conn, "/admin/settings")

    assert has_element?(view, ~s(a#tile-email[href="/admin/settings/email"]))
    assert has_element?(view, ~s(a[href="/admin/settings/registration"]))
    assert has_element?(view, ~s(a[href="/admin/settings/legal"]))
    assert view |> render() |> String.split("cj-menu-tile") |> length() == 4
  end

  test "WB20 a member of a network is sent away from the three pages", %{conn: conn} do
    McpHelpers.create_network("estudio")
    {conn, user} = log_in(conn)
    McpHelpers.add_member("estudio", user, "ana", ["role:admin"])

    for path <- ["/admin", "/admin/settings", "/admin/settings/email"] do
      assert {:error, {:redirect, %{to: "/"}}} = live(conn, path), path
    end

    for path <- ["/admin", "/admin/settings", "/admin/settings/email"] do
      assert {:error, {:redirect, %{to: "/log-in"}}} = live(build_conn(), path), path
    end
  end

  test "WB20 an operator reaches the menu but not the settings", %{conn: conn} do
    {conn, _} = log_in(conn, ["operator"])
    assert {:ok, _, _} = live(conn, "/admin")

    for path <- ["/admin/settings", "/admin/settings/email"] do
      assert {:error, {:redirect, %{to: "/"}}} = live(conn, path), path
    end
  end

  test "WB20 an account that lost its roles is sent away", %{conn: conn} do
    {conn, user} = log_in(conn, ["instance_admin"])

    :ok =
      RevokeRole.run(%{
        user_id: user.id,
        role: "instance_admin",
        actor: Tejente.Shared.Actor.system()
      })

    assert {:error, {:redirect, %{to: "/"}}} = live(conn, "/admin")
  end

  test "WB20 the menu is in Spanish too", %{conn: conn} do
    {conn, _} = log_in(conn, ["instance_admin", "operator"])
    conn = delete_req_header(conn, "accept-language")
    {:ok, _, html} = live(conn, "/admin")

    for text <- [
          "Hola, ",
          "Instancia",
          "La instancia",
          "Configuración",
          "Redes",
          "Crear, suspender, exportar y eliminar redes",
          "Costes de IA",
          "Lo que gasta cada red este mes y su presupuesto",
          "Entrega de eventos",
          "Bandejas, retraso y eventos fallidos",
          "Correo de la instancia: estado y correo de prueba",
          "Administración de la instancia",
          "Esta cuenta no es miembro de ninguna red"
        ] do
      assert html =~ text, text
    end
  end
end
