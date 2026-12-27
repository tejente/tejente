defmodule TejenteWeb.AiCreditScreensTest do
  # OR19–OR21: what the administrators of a network and the instance see of an AI credit.
  use TejenteWeb.Test.ConnCase, async: false

  import TejenteWeb.Test.AiCreditHelpers
  import TejenteWeb.Test.NetworkAiKeyHelpers

  alias TejenteWeb.Test.McpHelpers

  @key "sk-or-v1-0123456789abcdef-wxyz"

  defmodule Unreadable do
    @moduledoc "The spend cannot be read."
    def credit_spent(_scope, _since), do: raise("no database")
    def credits_spent(_scope, _sinces), do: raise("no database")
    def month_spent(_scope, _month), do: raise("no database")
  end

  setup %{conn: conn} do
    openrouter()
    network = McpHelpers.create_network(McpHelpers.unique("red"))
    {admin_conn, admin} = log_in(conn)
    McpHelpers.add_member(network, admin, "ana", [], true)
    {instance, _} = log_in(build_conn(), ["instance_admin"])
    %{conn: admin_conn, admin: admin, instance: instance, network: network}
  end

  defp page(conn, network) do
    {:ok, view, html} = live(conn, "/n/#{network}/settings/ai")
    {view, html}
  end

  defp menu(conn, network) do
    {:ok, view, _} = live(conn, "/n/#{network}")
    view
  end

  defp networks(conn) do
    {:ok, view, html} = live(conn, "/admin/networks")
    {view, html}
  end

  defp confirmation(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("#stop-using")
    |> LazyHTML.attribute("data-confirm")
    |> List.first()
  end

  defp save(view) do
    view |> form("#ai-form", ai: %{secret_value: @key}) |> render_submit()
    render_async(view, 5000)
  end

  defp unreadable do
    previous = Application.fetch_env!(:tejente_knowledge, :ai_costs_repository)
    Application.put_env(:tejente_knowledge, :ai_costs_repository, Unreadable)
    on_exit(fn -> Application.put_env(:tejente_knowledge, :ai_costs_repository, previous) end)
  end

  describe "OR19 Settings, AI" do
    test "OR19 in use: the credit, what is used and what is left", %{conn: conn, network: network} do
      grant(network)
      spend(network, "0.40")

      {view, _} = page(conn, network)
      assert has_element?(view, "#ai-state.cj-ok, #ai-state .cj-ok", "crédito de la instancia")
      assert has_element?(view, "#credit-granted", "1,00 $")
      assert has_element?(view, "#credit-used", "0,40 $")
      assert has_element?(view, "#credit-left", "0,60 $")
      assert has_element?(view, "#credit-state", "En uso")
      refute has_element?(view, "#ai-required")
    end

    test "OR19 not used: the network pays with its own key, and what is left stays", %{
      conn: conn,
      admin: admin,
      network: network
    } do
      grant(network)
      spend(network, "0.40")
      own_key(network, admin, @key)

      {view, _} = page(conn, network)
      assert has_element?(view, "#ai-state", "con su propia clave")
      assert has_element?(view, "#credit-state", "Sin usar: la red paga con su propia clave")
      assert has_element?(view, "#credit-left", "0,60 $")
      refute has_element?(view, "#ai-required")

      assert confirmation(view) =~ "lo que queda del crédito"
      view |> element("#stop-using") |> render_click()
      assert has_element?(view, "#credit-state", "En uso")
    end

    test "OR19 not used with the monthly limit reached: what is left waits for the limit", %{
      conn: conn,
      admin: admin,
      network: network
    } do
      own_key(network, admin, @key)
      grant(network)
      cap("7.77")
      spend(McpHelpers.create_network(McpHelpers.unique("otra")), "8.00")

      {view, html} = page(conn, network)

      assert has_element?(
               view,
               "#credit-state",
               "Lo que queda se usa, si se quita la clave, cuando el límite mensual de la instancia lo permita."
             )

      for text <- [html, render(view)], amount <- ["7,77", "7.77"], do: refute(text =~ amount)
    end

    test "OR19 not used and unreadable: nothing is promised", %{
      conn: conn,
      admin: admin,
      network: network
    } do
      own_key(network, admin, @key)
      grant(network)
      unreadable()

      {view, _} = page(conn, network)
      assert has_element?(view, "#credit-state", "Sin usar: la red paga con su propia clave.")
      refute has_element?(view, "#credit-state", "Lo que queda")
      refute has_element?(view, "#credit-state", "No queda")
    end

    test "OR19 spent: nothing left, never below zero, and what to do", %{
      conn: conn,
      network: network
    } do
      grant(network)
      spend(network, "1.75")

      {view, _} = page(conn, network)
      assert has_element?(view, "#ai-state .cj-warn", "agotado")
      assert has_element?(view, "#credit-used", "1,75 $")
      assert has_element?(view, "#credit-left", "0,00 $")
      refute has_element?(view, "#credit-left", "-")
      assert has_element?(view, "#credit-state", "Agotado")
      assert has_element?(view, "#credit-state", "clave de OpenRouter")
    end

    test "OR19 stopped by the monthly limit, whose amount the page does not have", %{
      conn: conn,
      network: network
    } do
      grant(network)
      cap("7.77")
      spend(McpHelpers.create_network(McpHelpers.unique("otra")), "8.00")

      {view, html} = page(conn, network)
      assert has_element?(view, "#ai-state .cj-warn", "límite mensual de la instancia")
      assert has_element?(view, "#credit-state", "límite mensual de la instancia")
      assert has_element?(view, "#credit-left", "1,00 $")

      for text <- [html, render(view)], amount <- ["7,77", "7.77"], do: refute(text =~ amount)
    end

    test "OR19 the amount of a cap that is not reached is not on the page either", %{
      conn: conn,
      network: network
    } do
      grant(network)
      cap("4321.00")

      {view, html} = page(conn, network)
      for text <- [html, render(view)], do: refute(text =~ ~r/4\.?,?321/)
    end

    test "OR19 a smaller spend than a cent is told as such", %{conn: conn, network: network} do
      grant(network)
      spend(network, "0.0004")

      {view, _} = page(conn, network)
      assert has_element?(view, "#credit-used", "menos de 0,01 $")
    end

    test "OR19 a spend that cannot be read shows no amount and breaks no screen", %{
      conn: conn,
      instance: instance,
      network: network
    } do
      grant(network)
      unreadable()

      {view, _} = page(conn, network)
      assert has_element?(view, "#ai-state .cj-warn", "no se puede comprobar")
      assert has_element?(view, "#credit-granted", "1,00 $")
      assert has_element?(view, "#credit-used", "no se puede leer ahora")
      assert has_element?(view, "#credit-left", "no se puede leer ahora")
      refute has_element?(menu(conn, network), "#ai-key-alert")

      {admin_view, _} = networks(instance)
      assert has_element?(admin_view, "#credit-#{network}", "no se puede comprobar")
      refute has_element?(admin_view, "#credit-#{network}", "0,00 $")
    end

    test "OR19 only the administrators of the network see it", %{network: network} do
      grant(network)
      spend(network, "1.00")

      {luis_conn, luis} = log_in(build_conn())
      McpHelpers.add_member(network, luis, "luis", [])
      view = menu(luis_conn, network)
      refute has_element?(view, "#ai-key-alert")
      refute render(view) =~ "1,00 $"

      assert {:error, {:redirect, %{to: to}}} = live(luis_conn, "/n/#{network}/settings/ai")
      assert to == "/n/#{network}"

      other = McpHelpers.create_network(McpHelpers.unique("otra"))
      {eva_conn, eva} = log_in(build_conn())
      McpHelpers.add_member(other, eva, "eva", [], true)

      assert {:error, {:redirect, %{to: "/networks"}}} =
               live(eva_conn, "/n/#{network}/settings/ai")
    end

    test "OR19 removing the key says what happens then", %{
      conn: conn,
      admin: admin,
      network: network
    } do
      own_key(network, admin, @key)
      {view, _} = page(conn, network)
      assert confirmation(view) =~ "la instancia vuelve a pagar"

      grant(network)
      spend(network, "1.00")
      {view, _} = page(conn, network)
      assert confirmation(view) =~ "No queda nada del crédito"
      assert confirmation(view) =~ "se detiene"
      refute confirmation(view) =~ "vuelve a pagar"
    end

    test "OR19 removing the key with the monthly limit reached says that the AI stops", %{
      conn: conn,
      admin: admin,
      network: network
    } do
      own_key(network, admin, @key)
      grant(network)
      cap("0.01")
      spend(McpHelpers.create_network(McpHelpers.unique("otra")), "0.02")

      {view, _} = page(conn, network)
      assert confirmation(view) =~ "límite mensual"
      assert confirmation(view) =~ "se detiene"
    end

    test "OR19 without credit, a network of open origin is told that the AI stops", %{
      conn: conn,
      admin: admin,
      network: network
    } do
      Tejente.Networks.Shared.Infrastructure.Repo.query!(
        "UPDATE networks.networks SET origin = 'open', opened_by = 'u-x' WHERE id = $1",
        [network]
      )

      own_key(network, admin, @key)
      {view, _} = page(conn, network)
      assert confirmation(view) =~ "deja de funcionar"
      refute confirmation(view) =~ "vuelve a pagar"
      refute has_element?(view, "#ai-credit")
    end

    test "OR19 a failing key of a network with credit does not promise that the instance pays", %{
      conn: conn,
      admin: admin,
      network: network
    } do
      own_key(network, admin, @key)
      grant(network)

      Tejente.Networks.Shared.Infrastructure.Repo.query!(
        "UPDATE networks.ai_keys SET failure = 'no_credit', failed_at = now() WHERE network_id = $1",
        [network]
      )

      {view, _} = page(conn, network)
      refute has_element?(view, "#ai-failure", "la instancia vuelve a pagar")
      assert has_element?(view, "#ai-failure", "lo que queda del crédito")
    end
  end

  describe "OR20 the notice on every screen" do
    test "OR20 it says that the credit is spent, leads to the page and goes with a key", %{
      conn: conn,
      network: network
    } do
      grant(network)
      open = menu(conn, network)
      refute has_element?(open, "#ai-key-alert")

      spend(network, "1.00")

      for path <- ["", "/settings", "/claims", "/settings/ai"] do
        {:ok, view, _} = live(conn, "/n/#{network}#{path}")
        assert has_element?(view, "#ai-key-alert", "crédito de IA de esta red se ha agotado")
        assert has_element?(view, ~s(#ai-key-alert a[href="/n/#{network}/settings/ai"]))
      end

      {:ok, grid, _} = live(conn, "/n/#{network}/settings")
      assert has_element?(grid, "#tile-ai.cj-tile-bad", "Crédito agotado")

      open = menu(conn, network)
      {view, _} = page(conn, network)
      save(view)
      refute has_element?(view, "#ai-key-alert")
      refute has_element?(open, "#ai-key-alert")
    end

    test "OR20 the monthly limit has its own, and a spent credit goes before it", %{
      conn: conn,
      network: network
    } do
      grant(network)
      cap("0.01")
      spend(McpHelpers.create_network(McpHelpers.unique("otra")), "0.02")

      view = menu(conn, network)
      assert has_element?(view, "#ai-key-alert", "límite mensual de IA de la instancia")
      {:ok, grid, _} = live(conn, "/n/#{network}/settings")
      assert has_element?(grid, "#tile-ai.cj-tile-bad", "Límite mensual alcanzado")

      spend(network, "1.00")
      html = render(menu(conn, network))
      assert [_, _] = String.split(html, ~s(id="ai-key-alert"))
      assert html =~ "se ha agotado"
      refute html =~ "límite mensual"
    end

    test "OR20 a key of its own that fails keeps its notice, alone, and one that works has none",
         %{conn: conn, admin: admin, network: network} do
      grant(network)
      spend(network, "1.00")
      own_key(network, admin, @key)
      refute has_element?(menu(conn, network), "#ai-key-alert")

      Tejente.Networks.Shared.Infrastructure.Repo.query!(
        "UPDATE networks.ai_keys SET failure = 'no_credit', failed_at = now() WHERE network_id = $1",
        [network]
      )

      html = render(menu(conn, network))
      assert [_, _] = String.split(html, ~s(id="ai-key-alert"))
      assert html =~ "no funciona"
      refute html =~ "se ha agotado"
    end
  end

  describe "OR21 the networks of the instance" do
    test "OR21 each network with credit has its amounts and its state, never its key", %{
      instance: instance,
      admin: admin,
      network: in_use
    } do
      [spent, own, capped] =
        for _ <- 1..3, do: McpHelpers.create_network(McpHelpers.unique("otra"))

      grant(in_use)
      spend(in_use, "0.40")
      grant(spent)
      spend(spent, "1.50")
      grant(own)
      McpHelpers.add_member(own, admin, "ana", [], true)
      own_key(own, admin, @key)

      {view, html} = networks(instance)
      assert has_element?(view, "#credit-#{in_use}", "1,00 $")
      assert has_element?(view, "#credit-#{in_use}", "0,40 $")
      assert has_element?(view, "#credit-#{in_use}", "0,60 $")
      assert has_element?(view, "#credit-#{in_use}", "En uso")
      assert has_element?(view, "#credit-#{spent}", "1,50 $")
      assert has_element?(view, "#credit-#{spent}", "0,00 $")
      assert has_element?(view, "#credit-#{spent}", "Agotado")
      assert has_element?(view, "#credit-#{own}", "Sin usar: paga con su propia clave")
      refute has_element?(view, "#credit-#{capped}")
      refute html =~ "wxyz"
      refute html =~ @key

      grant(capped)
      cap("1.00")

      {view, _} = networks(instance)
      assert has_element?(view, "#credit-#{capped}", "límite mensual")
      assert has_element?(view, "#credit-#{spent}", "Agotado")
    end

    test "AIK4 OR21 a key of its own that fails is told as failing, never as paying", %{
      instance: instance,
      admin: admin,
      network: with_credit
    } do
      [without, works] = for _ <- 1..2, do: McpHelpers.create_network(McpHelpers.unique("otra"))
      grant(with_credit)

      for id <- [without, works], do: McpHelpers.add_member(id, admin, "ana", [], true)
      for id <- [with_credit, without, works], do: own_key(id, admin, @key)

      Tejente.Networks.Shared.Infrastructure.Repo.query!(
        "UPDATE networks.ai_keys SET failure = 'no_credit', failed_at = now() WHERE network_id = ANY($1)",
        [[with_credit, without]]
      )

      {view, html} = networks(instance)

      for id <- [with_credit, without] do
        assert has_element?(
                 view,
                 "#ai-key-#{id} .cj-warn",
                 "Su propia clave de OpenRouter no funciona"
               )

        refute has_element?(view, "#ai-key-#{id}", "se paga con su propia clave")
      end

      assert has_element?(view, "#credit-#{with_credit}", "Sin usar")
      refute has_element?(view, "#credit-#{with_credit}", "paga con su propia clave")
      refute has_element?(view, "#credit-#{with_credit} .cj-ok")
      assert has_element?(view, "#ai-key-#{works}", "se paga con su propia clave")
      refute has_element?(view, "#ai-key-#{works} .cj-warn")
      refute html =~ "wxyz"
    end

    test "OR21 the page makes the same queries with 2 networks with credit as with 20", %{
      instance: instance,
      network: network
    } do
      others = for _ <- 1..19, do: McpHelpers.create_network(McpHelpers.unique("otra"))
      networks = [network | others]
      {two, rest} = Enum.split(networks, 2)

      # the same networks each time: only how many have a credit changes
      Enum.each(two, &grant/1)
      with_two = page_queries(fn -> networks(instance) end)
      Enum.each(rest, &grant/1)
      with_twenty = page_queries(fn -> networks(instance) end)

      assert Enum.any?(with_two, &spend_read?/1)
      assert Enum.count(with_two, &spend_read?/1) == Enum.count(with_twenty, &spend_read?/1)
      assert Enum.frequencies(with_two) == Enum.frequencies(with_twenty)
    end
  end

  test "OR19 OR20 OR21 a network without credit reads no spend and shows what it showed", %{
    conn: conn,
    instance: instance,
    admin: admin,
    network: network
  } do
    visitor = McpHelpers.create_network(McpHelpers.unique("visita"))
    McpHelpers.add_member(visitor, admin, "ana", [], true)

    Tejente.Networks.Shared.Infrastructure.Repo.query!(
      "UPDATE networks.networks SET origin = 'open', opened_by = 'u-x' WHERE id = $1",
      [visitor]
    )

    own_key(visitor, admin, @key)

    reads =
      spend_reads(fn ->
        for id <- [network, visitor] do
          refute has_element?(menu(conn, id), "#ai-key-alert")
          {:ok, _, _} = live(conn, "/n/#{id}/settings")
          {view, _} = page(conn, id)
          refute has_element?(view, "#ai-credit")
        end

        {view, _} = networks(instance)
        assert has_element?(view, "#ai-key-#{network}", "la paga la instancia")
        assert has_element?(view, "#ai-key-#{visitor}", "con su propia clave")
        refute has_element?(view, "#credit-#{network}")
        refute has_element?(view, "#credit-#{visitor}")
      end)

    assert reads == []
  end

  # the queries on what was spent with a credit that `fun` makes
  defp spend_reads(fun), do: fun |> page_queries() |> Enum.filter(&spend_read?/1)

  defp spend_read?(query), do: query =~ ~r/ai_usage_log|ai_credit_months/

  # every query of `fun` on the three repos, by this test or by a screen it opened
  defp page_queries(fun) do
    test = self()
    id = "ai-credit-screens-#{System.unique_integer([:positive])}"

    events =
      for repo <- [
            Tejente.Accounts.Shared.Infrastructure.Repo,
            Tejente.Knowledge.Shared.Infrastructure.Repo,
            Tejente.Networks.Shared.Infrastructure.Repo
          ],
          do: repo.config()[:telemetry_prefix] ++ [:query]

    :telemetry.attach_many(
      id,
      events,
      fn _event, _measures, %{query: query}, _config ->
        if test in [self() | Process.get(:"$callers", [])], do: send(test, {:query, query})
      end,
      nil
    )

    try do
      fun.()
    after
      :telemetry.detach(id)
    end

    drain([])
  end

  defp drain(queries) do
    receive do
      {:query, query} -> drain([query | queries])
    after
      0 -> queries
    end
  end
end
