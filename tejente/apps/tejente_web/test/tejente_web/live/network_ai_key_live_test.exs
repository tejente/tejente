defmodule TejenteWeb.NetworkAiKeyLiveTest do
  # AIK1-AIK6: Settings > AI of a network, its notice, and the demand of the instance.
  use TejenteWeb.Test.ConnCase, async: false

  import ExUnit.CaptureLog
  import TejenteWeb.Test.NetworkAiKeyHelpers

  alias Tejente.Knowledge.Shared.Application.Context
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Networks.Settings.Application.RequireNetworkAiKey
  alias Tejente.Shared.Actor
  alias TejenteWeb.{Composition, Net}
  alias TejenteWeb.Test.McpHelpers

  @key "sk-or-v1-0123456789abcdef-wxyz"

  setup %{conn: conn} do
    openrouter()
    # the limit of tests is counted by network, and lives as long as the server
    network = McpHelpers.create_network(McpHelpers.unique("red"))
    {admin_conn, admin} = log_in(conn)
    McpHelpers.add_member(network, admin, "ana", [], true)
    {luis_conn, luis} = log_in(build_conn())
    McpHelpers.add_member(network, luis, "luis", [])
    %{conn: admin_conn, luis: luis_conn, admin: admin, network: network}
  end

  defp open(conn, network), do: live(conn, "/n/#{network}/settings/ai")

  defp save(view, key \\ @key) do
    view |> form("#ai-form", ai: %{secret_value: key}) |> render_submit()
    render_async(view, 5000)
  end

  defp demand(network, required \\ true) do
    :ok =
      RequireNetworkAiKey.run(%{
        actor: Actor.user("root", ["networks.network.require_ai_key"]),
        id: network,
        required: required
      })
  end

  # as a scheduled run or an import would
  defp embed(network), do: Context.embed!(Composition.scheduled_deps(network), ["one"], :document)

  test "AIK1 Settings leads to it; a member, another administrator and the instance cannot enter",
       %{
         conn: conn,
         luis: luis,
         network: network
       } do
    {:ok, grid, _} = live(conn, "/n/#{network}/settings")
    assert has_element?(grid, ~s(a#tile-ai[href="/n/#{network}/settings/ai"]), "IA")

    other = McpHelpers.create_network(McpHelpers.unique("otra"))
    {eva_conn, eva} = log_in(build_conn())
    McpHelpers.add_member(other, eva, "eva", [], true)
    {instance, _} = log_in(build_conn(), ["instance_admin"])

    assert {:error, {:redirect, %{to: to}}} = open(luis, network)
    assert to == "/n/#{network}"

    for conn <- [eva_conn, instance],
        do: assert({:error, {:redirect, %{to: "/networks"}}} = open(conn, network))
  end

  test "AIK1 AIK2 test and save: every model is asked with the key, and it is never shown", %{
    conn: conn,
    network: network
  } do
    {:ok, view, _} = open(conn, network)
    assert has_element?(view, "#ai-state", "la instancia paga")

    log = capture_log([level: :debug], fn -> save(view) end)
    refute log =~ @key

    for path <- ["/key", "/embeddings", "/chat/completions"],
        do: assert_received({:openrouter, ^path, @key})

    assert has_element?(view, "#ai-info", "guardada")
    assert has_element?(view, "#ai-state", "con su propia clave")
    assert has_element?(view, "#ai-key", "wxyz")
    refute render(view) =~ @key
    refute inspect(:sys.get_state(view.pid)) =~ @key

    {:ok, _view, html} = open(conn, network)
    refute html =~ @key
  end

  test "AIK3 its AI is paid with it from the next call, and with the one of the instance once removed",
       %{
         conn: conn,
         admin: admin,
         network: network
       } do
    other = McpHelpers.create_network(McpHelpers.unique("otra"))
    instance = instance_key()
    embed(network)
    assert_received {:openrouter, "/embeddings", ^instance}

    own_key(network, admin, @key)
    embed(network)
    assert_received {:openrouter, "/embeddings", @key}
    embed(other)
    assert_received {:openrouter, "/embeddings", ^instance}

    {:ok, view, _} = open(conn, network)
    view |> element("#stop-using") |> render_click()
    assert has_element?(view, "#ai-state", "la instancia paga")
    refute has_element?(view, "#stop-using")
    embed(network)
    assert_received {:openrouter, "/embeddings", ^instance}
  end

  test "AIK2 a failed test saves nothing, keeps what there was and says why, with no text of OpenRouter",
       %{conn: conn, admin: admin, network: network} do
    own_key(network, admin, "sk-or-v1-0123456789abcdef-prev")
    {:ok, view, _} = open(conn, network)

    for {path, status, said} <- [
          {"/key", 401, "rechaza la clave"},
          {"/embeddings", 402, "saldo"},
          {"/embeddings", 403, "límite de gasto"},
          {"/chat/completions", 404, "modelo de lenguaje"}
        ] do
      openrouter(refuse(path, status))
      save(view)
      assert has_element?(view, "#ai-error", "No se ha guardado nada")
      assert has_element?(view, "#ai-error", said)
      refute render(view) =~ "text of the provider"
      assert has_element?(view, "#ai-key", "prev")
    end

    openrouter(fn "/key" -> {200, %{data: %{is_management_key: true}}} end)
    save(view)
    assert has_element?(view, "#ai-error", "clave de gestión")

    save(view, "no es una clave")
    assert has_element?(view, "#ai-error", "No es una clave de OpenRouter")
  end

  test "AIK2 at most 10 tests per network and hour", %{conn: conn, network: network} do
    openrouter(refuse("/key", 401))
    {:ok, view, _} = open(conn, network)
    for _ <- 1..10, do: save(view)
    for _ <- 1..10, do: assert_received({:openrouter, "/key", _})
    save(view)
    assert has_element?(view, "#ai-error", "Demasiadas pruebas")
    refute_received {:openrouter, _, _}
  end

  test "AIK4 when it fails its administrators see it everywhere, nobody else pays, and it goes when it works",
       %{conn: conn, luis: luis, admin: admin, network: network} do
    own_key(network, admin, @key)
    openrouter(refuse("/embeddings", 402))
    error = assert_raise DomainError, fn -> embed(network) end
    assert Gettext.with_locale(TejenteWeb.Gettext, "es", fn -> Net.message(error) end) =~ "clave"
    assert_received {:openrouter, "/embeddings", @key}
    refute_received {:openrouter, _, _}

    {:ok, menu, _} = live(conn, "/n/#{network}")
    assert has_element?(menu, "#ai-key-alert", "no funciona")
    assert has_element?(menu, ~s(#ai-key-alert a[href="/n/#{network}/settings/ai"]))
    {:ok, menu, _} = live(luis, "/n/#{network}")
    refute has_element?(menu, "#ai-key-alert")

    {:ok, view, _} = open(conn, network)
    assert has_element?(view, "#ai-state", "no funciona")
    assert has_element?(view, "#ai-failure", "saldo")
    {:ok, grid, _} = live(conn, "/n/#{network}/settings")
    assert has_element?(grid, "#tile-ai.cj-tile-bad")

    openrouter()
    embed(network)
    {:ok, view, _} = open(conn, network)
    refute has_element?(view, "#ai-failure")
    refute has_element?(view, "#ai-key-alert")
  end

  describe "AIK6 the instance demands a key" do
    test "AIK6 without one the setup is pending: its administrators are told, and its AI does not work",
         %{
           conn: conn,
           luis: luis,
           network: network
         } do
      demand(network)

      {:ok, menu, _} = live(conn, "/n/#{network}")
      assert has_element?(menu, "#ai-key-alert", "configuración")
      {:ok, menu, _} = live(luis, "/n/#{network}")
      refute has_element?(menu, "#ai-key-alert")

      error = assert_raise DomainError, fn -> embed(network) end
      assert error.code == :network_ai_key_missing

      assert Gettext.with_locale(TejenteWeb.Gettext, "es", fn -> Net.message(error) end) =~
               "configuración"

      refute_received {:openrouter, _, _}

      {:ok, grid, _} = live(conn, "/n/#{network}/settings")
      assert has_element?(grid, "#tile-ai.cj-tile-warn", "Falta la clave")

      {:ok, view, _} = open(conn, network)
      assert has_element?(view, "#ai-state", "pendiente")
      assert has_element?(view, "#ai-required")

      save(view)
      assert has_element?(view, "#ai-state", "con su propia clave")
      # the notice of the layout goes with the message to every open screen
      refute has_element?(view, "#ai-key-alert")
      flush()
      embed(network)
      assert_received {:openrouter, "/embeddings", @key}
    end

    test "AIK6 the instance admin demands it from its screen, and sees whether it has one but not which",
         %{
           conn: conn,
           admin: admin,
           network: network
         } do
      {instance, _} = log_in(build_conn(), ["instance_admin"])
      {:ok, menu, _} = live(conn, "/n/#{network}")
      {:ok, view, _} = live(instance, "/admin/networks")
      assert has_element?(view, "#ai-key-#{network}", "la paga la instancia")

      view |> element("#require-key-#{network}") |> render_click()
      assert has_element?(view, "#ai-key-#{network}", "Configuración pendiente")
      # the screen its administrator has open says it at once
      assert has_element?(menu, "#ai-key-alert")

      own_key(network, admin, @key)
      {:ok, view, html} = live(instance, "/admin/networks")
      assert has_element?(view, "#ai-key-#{network}", "obligatoria")
      refute html =~ "wxyz"

      view |> element("#free-key-#{network}") |> render_click()
      assert has_element?(view, "#require-key-#{network}")
      assert has_element?(view, "#ai-key-#{network}", "con su propia clave")
    end

    test "AIK1 the export of the network has nothing of its key", %{
      admin: admin,
      network: network
    } do
      own_key(network, admin, @key)
      {instance, _} = log_in(build_conn(), ["instance_admin"])
      body = instance |> get("/admin/networks/#{network}/export") |> response(200)
      refute body =~ @key
      refute body =~ "wxyz"
    end
  end

  defp flush do
    receive do
      {:openrouter, _, _} -> flush()
    after
      0 -> :ok
    end
  end
end
