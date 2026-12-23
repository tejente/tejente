defmodule TejenteWeb.Onboarding.NetworkStepTest do
  # ON10–ON13: step 2 of the onboarding and where leaving it leads.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Networks.Networks.Application.{DeleteNetwork, ListNetworks}
  alias Tejente.Shared.Actor
  alias TejenteWeb.Test.{McpHelpers, SetupFakes}

  setup %{conn: conn} do
    SetupFakes.use!()
    {conn, user} = log_in(conn, ["instance_admin"])
    %{conn: conn, user: user}
  end

  defp open(conn, path \\ "/setup") do
    {:ok, view, _html} = live(conn, path)
    render_async(view, 30_000)
    view
  end

  defp step_two(conn) do
    view = open(conn)
    view |> element("#setup-continue") |> render_click()
    view
  end

  defp type(view, field, value) do
    view
    |> element("#setup-network")
    |> render_change(%{"_target" => ["network", field], "network" => %{field => value}})
  end

  defp create(view, name, address),
    do:
      view
      |> element("#setup-network")
      |> render_submit(%{"network" => %{"name" => name, "address" => address}})

  defp address(view),
    do: view |> element("#network-address") |> render() |> attribute("value")

  defp attribute(html, name) do
    case Regex.run(~r/ #{name}="([^"]*)"/, html) do
      [_, value] -> value
      nil -> ""
    end
  end

  defp networks do
    {:ok, networks} = ListNetworks.run(%{actor: Actor.system()})
    Enum.map(networks, &{&1.id, &1.name})
  end

  test "ON12 Continue leads to the name and the address, and Back to the checks", %{conn: conn} do
    view = step_two(conn)

    assert has_element?(view, "#onboarding-steps [aria-current=step]", "Crear la primera red")
    assert render(view) =~ "Crea tu primera red"
    assert render(view) =~ "la dirección, no."
    assert has_element?(view, ".cj-address-prefix", "/n/")

    view |> element("#setup-back") |> render_click()
    assert has_element?(view, "#onboarding-steps [aria-current=step]", "Comprobar el sistema")
  end

  test "ON12 the address follows the name until it is edited", %{conn: conn} do
    view = step_two(conn)

    for {name, address} <- [
          {"Estudio Norte", "estudio-norte"},
          {"  Peña & Hijos, S.L. ", "pena-hijos-s-l"},
          {"3º Ñandú", "3-nandu"},
          {"Straße Øst", "strasse-ost"},
          {"¿?", ""},
          {String.duplicate("a", 62) <> " b", String.duplicate("a", 62)}
        ] do
      type(view, "name", name)
      assert address(view) == address
    end

    type(view, "address", "norte")
    type(view, "name", "Otra cosa")
    assert address(view) == "norte"

    # emptied, it follows the name again
    type(view, "address", "")
    type(view, "name", "Estudio")
    assert address(view) == "estudio"
  end

  test "ON11 creates the network with the address of its name", %{conn: conn} do
    view = step_two(conn)
    create(view, "Estudio Norte", "estudio-norte")

    assert networks() == [{"estudio-norte", "Estudio Norte"}]
    assert has_element?(view, "#onboarding-steps [aria-current=step]", "Nombrar a su")
    assert render(view) =~ "¿Quién administrará Estudio Norte?"
    refute has_element?(view, "#setup-back")
  end

  test "ON11 creates the network with an edited address", %{conn: conn} do
    view = step_two(conn)
    type(view, "name", "Estudio Norte")
    type(view, "address", "norte")
    create(view, "Estudio Norte", "norte")

    assert networks() == [{"norte", "Estudio Norte"}]
  end

  for delete? <- [false, true] do
    test "ON12 a taken address is explained on the field (deleted network: #{delete?})",
         %{conn: conn} do
      view = step_two(conn)
      McpHelpers.create_network("estudio")

      if unquote(delete?),
        do: {:ok, _} = DeleteNetwork.run(%{actor: Actor.system(), id: "estudio"})

      create(view, "Otra", "estudio")

      assert view |> element("#network-address-error") |> render() =~ "ya está en uso"
      refute Enum.any?(networks(), &(elem(&1, 1) == "Otra"))
    end
  end

  test "ON12 a name and an address that cannot be are explained on their field", %{conn: conn} do
    view = step_two(conn)

    create(view, "  ", "estudio")
    assert has_element?(view, "#network-name-error")

    create(view, "Estudio", "-Estudio Norte")
    assert has_element?(view, "#network-address-error")

    create(view, "¿?", "")
    assert has_element?(view, "#network-address-error")

    create(view, String.duplicate("a", 101), "largo")
    assert has_element?(view, "#network-name-error")

    assert networks() == []
  end

  test "ON12 step 2 is not reached without the checks, by event or by address", %{conn: conn} do
    SetupFakes.set(llm: :rejected_key)
    view = open(conn, "/setup?step=network")
    refute has_element?(view, "#setup-network")

    render_click(view, "continue")
    render_submit(view, "create_network", %{"network" => %{"name" => "E", "address" => "e"}})
    render_change(view, "change_network", %{"network" => %{"name" => "E"}})
    refute has_element?(view, "#setup-network")
    assert networks() == []
  end

  test "ON12 changing the language keeps the step, after checking again", %{conn: conn} do
    view = step_two(conn)

    assert has_element?(
             view,
             ~s(#language-picker input[name="return_to"][value="/setup?step=network"])
           )

    conn = post(conn, "/language", %{"locale" => "en", "return_to" => "/setup?step=network"})
    view = conn |> recycle() |> open("/setup?step=network")

    assert has_element?(view, "#setup-network")
    assert render(view) =~ "Create your first network"
  end

  test "ON13 leaving after step 2 and signing in again opens step 3", %{conn: conn, user: user} do
    conn |> step_two() |> create("Estudio", "estudio")

    conn =
      post(build_conn(), "/log-in", %{
        "user" => %{"email" => user.email, "password" => user.password}
      })

    assert redirected_to(conn) == "/setup"

    {:ok, view, html} = conn |> recycle() |> live("/setup")
    assert html =~ "¿Quién administrará Estudio?"
    refute has_element?(view, "#setup-network")
    assert networks() == [{"estudio", "Estudio"}]
  end

  test "ON11 a page left open cannot make a second network", %{conn: conn} do
    first = step_two(conn)
    second = step_two(conn)

    create(first, "Estudio", "estudio")
    create(second, "Norte", "norte")

    assert networks() == [{"estudio", "Estudio"}]
    assert_redirect(second, "/setup")
  end
end
