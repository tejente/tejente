defmodule TejenteWeb.AdminAiCostsLiveTest do
  @moduledoc "AI5, AI6 (ADR-048): the instance AI cost panel and its budgets."
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Knowledge.Shared.Domain.{AiBudget, Scope}
  alias Tejente.Knowledge.Shared.Infrastructure.{EctoAiUsageLog, Repo}
  alias TejenteWeb.Test.{McpHelpers, ReportClock}

  setup %{conn: conn} do
    ReportClock.freeze()
    Repo.query!("TRUNCATE knowledge.ai_usage_log, knowledge.ai_budgets RESTART IDENTITY")

    McpHelpers.create_network("estudio", [
      %{"id" => "projects", "owner" => "role:partner", "policy" => %{"level" => "open"}}
    ])

    {admin_conn, _admin} = log_in(conn, ["instance_admin"])
    seed()
    %{conn: admin_conn}
  end

  defp seed do
    now = ReportClock.utc_now()

    :ok =
      EctoAiUsageLog.record(
        Scope.new("estudio"),
        entry(%{at: DateTime.add(now, -2, :hour), cost: Decimal.new("12.30")})
      )

    :ok =
      EctoAiUsageLog.record(
        Scope.new("estudio"),
        entry(%{
          at: DateTime.add(now, -2, :hour),
          cost: Decimal.new("0.30"),
          kind: "embedding",
          operation: "embedding:query",
          prompt_tokens: 200,
          completion_tokens: 0,
          api_key_id: "key_1",
          api_key_name: "mcp-ana"
        })
      )

    :ok =
      EctoAiUsageLog.record(
        Scope.new("estudio"),
        entry(%{at: DateTime.add(now, -3, :day), cost: Decimal.new("5.0")})
      )
  end

  defp entry(overrides) do
    Map.merge(
      %{
        at: DateTime.utc_now(),
        kind: "chat",
        operation: "extract-claims/3",
        model: "anthropic/claude-haiku-5.5",
        prompt_tokens: 100,
        completion_tokens: 20,
        total_tokens: 120,
        cached_tokens: 0,
        cost: Decimal.new("0.0012"),
        cost_source: "provider",
        status: "ok",
        actor_id: "ana"
      },
      overrides
    )
  end

  test "AI5 the instance admin sees every network's spend, with members and keys", %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/admin/ai-costs")

    assert html =~ "Costes de IA de la instancia"
    assert has_element?(view, ~s([data-network="estudio"]), "17,60 $")
    assert html =~ "ana"
    assert html =~ "mcp-ana"
    assert html =~ "Ingesta · extraer afirmaciones"
    assert html =~ "Por miembro"
    assert html =~ "Por clave"
  end

  test "AI5 only the instance admin gets in", %{conn: _conn} do
    {plain, _user} = log_in(build_conn())

    assert {:error, {:redirect, %{to: "/", flash: %{"error" => _}}}} =
             live(plain, ~p"/admin/ai-costs")

    assert {:error, {:redirect, %{to: "/log-in"}}} = live(build_conn(), ~p"/admin/ai-costs")
  end

  test "AI5 the period changes the totals but not the budget month", %{conn: conn} do
    :ok =
      EctoAiUsageLog.save_budget(%Tejente.Knowledge.Shared.Domain.AiBudget{
        network_id: "estudio",
        monthly_limit: 20.0,
        alert_at: 0.8,
        updated_at: DateTime.utc_now(),
        updated_by: "admin"
      })

    {:ok, view, _html} = live(conn, ~p"/admin/ai-costs")

    assert view |> element(~s(button[phx-value-range="today"])) |> render_click() =~ "12,60 $"

    # The spend of the row is the period's; the budget is still the month to date.
    assert has_element?(view, ~s([data-network="estudio"]), "17,60 $ de 20,00 $")
  end

  test "AI5 «Todas las redes» hides the detail and survives a period change", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/admin/ai-costs")

    view |> element("#costs-network") |> render_change(%{"network" => ""})
    assert has_element?(view, ".cj-empty", "Elige una red")

    view |> element(~s(button[phx-value-range="today"])) |> render_click()
    assert has_element?(view, ".cj-empty", "Elige una red")
  end

  test "AI6 the instance admin sets a budget; the alert and the bar follow it", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/admin/ai-costs")

    view
    |> element(~s(button[phx-click="edit_budget"][phx-value-network="estudio"]))
    |> render_click()

    html =
      view
      |> form("#budget-estudio", budget: %{network: "estudio", limit: "20,00", alert: "80"})
      |> render_submit()

    assert html =~ "Presupuesto guardado."
    assert html =~ "ha superado el 80 %"
    assert has_element?(view, ~s([data-network="estudio"]), "! 88 %")

    view
    |> element(~s(button[phx-click="edit_budget"][phx-value-network="estudio"]))
    |> render_click()

    html =
      view
      |> form("#budget-estudio", budget: %{network: "estudio", limit: "10", alert: "80"})
      |> render_submit()

    assert html =~ "ha pasado su presupuesto mensual"
    assert html =~ "! 176 %"
  end

  test "AI6 clearing a budget asks once and leaves the network without one", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/admin/ai-costs")

    view
    |> element(~s(button[phx-click="edit_budget"][phx-value-network="estudio"]))
    |> render_click()

    view
    |> form("#budget-estudio", budget: %{network: "estudio", limit: "15", alert: "80"})
    |> render_submit()

    view
    |> element(~s(button[phx-click="edit_budget"][phx-value-network="estudio"]))
    |> render_click()

    view
    |> element(~s(button[phx-click="ask_clear"][phx-value-network="estudio"]))
    |> render_click()

    html =
      view
      |> element(~s(button[phx-click="clear_budget"][phx-value-network="estudio"]))
      |> render_click()

    assert html =~ "Presupuesto quitado."
    assert html =~ "Sin presupuesto"
  end

  test "AI5 the CSV carries one row per network and the month-to-date spend", %{conn: conn} do
    conn = get(conn, "/admin/ai-costs.csv?range=month")

    assert conn.status == 200
    assert get_resp_header(conn, "content-type") |> hd() =~ "text/csv"
    assert conn.resp_body =~ "estudio"
    assert conn.resp_body =~ "17.600000"
  end

  test "AI6 a budget with an invalid limit is refused", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/admin/ai-costs")

    view
    |> element(~s(button[phx-click="edit_budget"][phx-value-network="estudio"]))
    |> render_click()

    html =
      view
      |> form("#budget-estudio", budget: %{network: "estudio", limit: "0", alert: "80"})
      |> render_submit()

    assert html =~ "El límite debe ser un número mayor que 0."
  end

  test "AIK5 what a network pays with its own key goes apart, on the screen and last in the CSV",
       %{
         conn: conn
       } do
    :ok =
      EctoAiUsageLog.save_budget(%AiBudget{
        network_id: "estudio",
        monthly_limit: 20.0,
        alert_at: 0.9,
        updated_at: DateTime.utc_now(),
        updated_by: "admin"
      })

    {:ok, view, _} = live(conn, ~p"/admin/ai-costs")
    refute has_element?(view, "#own-keys-spend")
    spend = view |> element("#instance-spend") |> render()
    budgets = view |> element(~s(tr[data-network="estudio"] .cj-budget)) |> render()

    :ok =
      EctoAiUsageLog.record(
        Scope.new("estudio"),
        entry(%{
          at: DateTime.add(ReportClock.utc_now(), -1, :hour),
          cost: Decimal.new("50.0"),
          key_source: "network"
        })
      )

    {:ok, view, _} = live(conn, ~p"/admin/ai-costs")
    assert view |> element("#instance-spend") |> render() == spend
    assert view |> element(~s(tr[data-network="estudio"] .cj-budget)) |> render() == budgets
    assert has_element?(view, "#own-keys-spend", "50,00")
    assert has_element?(view, ~s(tr[data-network="estudio"]), "con su propia clave")

    [header | rows] =
      conn |> get("/admin/ai-costs.csv?range=month") |> response(200) |> String.split("\n")

    assert String.ends_with?(header, "budget_status,own_key_spend")
    assert rows |> Enum.find(&(&1 =~ "estudio")) |> String.ends_with?(",50.000000")
  end
end
