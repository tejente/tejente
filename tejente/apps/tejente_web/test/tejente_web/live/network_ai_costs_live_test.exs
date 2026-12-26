defmodule TejenteWeb.NetworkAiCostsLiveTest do
  @moduledoc "AI7, AI8 (ADR-048): a network admin sees only its network's AI spend."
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

    {admin_conn, admin} = log_in(conn)
    McpHelpers.add_member("estudio", admin, "ana", ["role:partner"], true)

    {luis_conn, luis} = log_in(build_conn())
    McpHelpers.add_member("estudio", luis, "luis", [])

    seed()

    :ok =
      EctoAiUsageLog.save_budget(%AiBudget{
        network_id: "estudio",
        monthly_limit: 20.0,
        alert_at: 0.8,
        updated_at: DateTime.utc_now(),
        updated_by: "admin"
      })

    %{conn: admin_conn, luis: luis_conn}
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

    # Another network's spend: it must never appear on this screen.
    :ok =
      EctoAiUsageLog.record(
        Scope.new("coop"),
        entry(%{at: DateTime.add(now, -2, :hour), cost: Decimal.new("99.0"), actor_id: "luis"})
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

  test "AI7 the network admin sees its own spend, members and keys", %{conn: conn} do
    {:ok, _view, html} = live(conn, "/n/estudio/admin?tab=costs")

    assert html =~ "Costes de IA"
    assert html =~ "17,60 $"
    assert html =~ "Por miembro"
    assert html =~ "Por clave"
    assert html =~ "ana"
    assert html =~ "mcp-ana"
    assert html =~ "Ingesta · extraer afirmaciones"
    refute html =~ "99,00 $"
    refute html =~ "luis"
  end

  test "AI7 the budget is read-only here and warns at the threshold", %{conn: conn} do
    {:ok, view, html} = live(conn, "/n/estudio/admin?tab=costs")

    assert html =~ "ha superado el 80 %"
    assert html =~ "88 % · 17,60 $ de 20,00 $"
    refute has_element?(view, ~s(button[phx-click="edit_budget"]))
    refute has_element?(view, ~s(button[phx-click="save_budget"]))
  end

  test "AI7 a member who does not administer the network is sent back", %{luis: luis} do
    assert {:error, {:redirect, %{to: "/n/estudio", flash: %{"error" => _}}}} =
             live(luis, "/n/estudio/admin?tab=costs")
  end

  test "AI8 the admin's session is the member; the key is the one used", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/n/estudio/admin?tab=costs")

    assert has_element?(view, ~s([data-network]), "mcp-ana")
  end

  test "AIK5 it splits what each key paid, and the budget counts only the instance's", %{
    conn: conn
  } do
    {:ok, view, _} = live(conn, "/n/estudio/admin?tab=costs")
    refute has_element?(view, "#costs-by-payer")
    before = view |> element(".cj-budget-line") |> render()

    :ok =
      EctoAiUsageLog.record(
        Scope.new("estudio"),
        entry(%{
          at: DateTime.add(ReportClock.utc_now(), -1, :hour),
          cost: Decimal.new("50.0"),
          key_source: "network"
        })
      )

    {:ok, view, html} = live(conn, "/n/estudio/admin?tab=costs")
    # 12.30 + 0.30 + 5.00 of the instance and 50.00 of the network
    assert html =~ "67,60"
    assert has_element?(view, "#costs-by-payer", "50,00")
    assert has_element?(view, "#costs-by-payer", "17,60")
    assert html =~ "pagada por la red"
    assert view |> element(".cj-budget-line") |> render() == before
  end
end
