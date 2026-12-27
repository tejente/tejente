defmodule TejenteWeb.Onboarding.FirstAreaScreensTest do
  # ON41: each of the three screens that create a network leaves it with the area `general`.
  use TejenteWeb.Test.ConnCase, async: false

  import TejenteWeb.Test.OpenRegistrationHelpers

  alias Tejente.Networks.Settings.Infrastructure.Persistence.EctoSettingsRepository, as: Settings
  alias TejenteWeb.Test.SetupFakes

  @description "Criterios generales de la red, mientras no tenga áreas más concretas."

  defp assert_first_area(network) do
    assert Settings.search(network).areas == [
             %{
               "id" => "general",
               "owner" => "role:admin",
               "description" => @description,
               "policy" => %{}
             }
           ]
  end

  test "ON41 the onboarding of the instance creates the network with the area", %{conn: conn} do
    SetupFakes.use!()
    {conn, _} = log_in(conn, ["instance_admin"])
    {:ok, view, _} = live(conn, "/setup")
    render_async(view, 30_000)
    view |> element("#setup-continue") |> render_click()

    view
    |> element("#setup-network")
    |> render_submit(%{"network" => %{"name" => "Estudio Norte", "address" => "estudio-norte"}})

    assert_first_area("estudio-norte")
  end

  test "ON41 the screen of the networks of the instance creates it with the area", %{conn: conn} do
    {conn, _} = log_in(conn, ["instance_admin"])
    {:ok, view, _} = live(conn, "/admin/networks")

    view |> form("#create-form", create: %{id: "estudio", name: "Estudio"}) |> render_submit()

    assert_first_area("estudio")
  end

  test "ON41 open registration creates it with the area", %{conn: conn} do
    open_registration()
    conn = account(conn, "ana-#{System.unique_integer([:positive])}@example.com")
    network(recycle(conn), "Estudio Norte")

    assert_first_area("estudio-norte")
  end
end
