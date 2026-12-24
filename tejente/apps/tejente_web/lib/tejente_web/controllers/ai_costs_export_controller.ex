defmodule TejenteWeb.AiCostsExportController do
  @moduledoc """
  ADR-048: the instance AI cost report as CSV, one row per network. Same permission and same
  report as the panel; the use case authorizes the actor. The CSV is an exchange format: its headers and
  words are English whatever the language of the person who downloads it (ADR-059). `spend` is everything the
  network spent and `own_key_spend`, the last column, the part it paid with its own key (AIK5).
  """
  use TejenteWeb, :controller

  alias Tejente.Knowledge.Shared.Application.AiCosts
  alias Tejente.Networks.Networks.Application.ListNetworks
  alias TejenteWeb.Costs

  @ranges %{"today" => :today, "week" => :week, "days30" => :days30, "month" => :month}
  @header [
    "network",
    "name",
    "spend",
    "calls",
    "prompt_tokens",
    "completion_tokens",
    "average_cost",
    "monthly_budget",
    "spent_month",
    "budget_status",
    "own_key_spend"
  ]

  def show(conn, params) do
    actor = conn.assigns.current_actor
    range = Map.get(@ranges, params["range"] || "month", :month)
    model = blank(params["model"])

    case AiCosts.report(actor, %{range: range, model: model}) do
      {:ok, report} ->
        csv = csv(report, names(actor))

        conn
        |> put_resp_content_type("text/csv")
        |> put_resp_header("content-disposition", ~s(attachment; filename="costes-ia.csv"))
        |> send_resp(200, csv)

      {:error, _} ->
        conn |> put_status(:forbidden) |> text("Forbidden")
    end
  end

  defp names(actor) do
    case ListNetworks.run(%{actor: actor}) do
      {:ok, networks} -> Map.new(networks, &{&1.id, &1.name})
      {:error, _} -> %{}
    end
  end

  defp csv(report, names) do
    budgets = Map.new(report.budgets, &{&1.network_id, &1})
    rows = Enum.map(report.networks, &row(&1, names, budgets))

    [@header | rows]
    |> Enum.map_join(
      "\n",
      &Enum.map_join(&1, ",", fn field -> field |> to_string() |> csv_field() end)
    )
    |> Kernel.<>("\n")
  end

  defp row(spend, names, budgets) do
    [
      spend.network_id || "instance",
      Map.get(names, spend.network_id, "Instance (no network)"),
      Costs.amount(spend.cost, 6),
      Integer.to_string(spend.calls),
      Integer.to_string(spend.prompt_tokens),
      Integer.to_string(spend.completion_tokens),
      Costs.amount(average(spend), 6)
    ] ++
      budget_columns(Map.get(budgets, spend.network_id)) ++
      [Costs.amount(spend.own_key_cost, 6)]
  end

  defp average(%{calls: 0}), do: Decimal.new(0)
  defp average(%{calls: calls, cost: cost}), do: Decimal.div(cost, calls)

  defp budget_columns(nil), do: ["", "", "no_budget"]

  defp budget_columns(budget),
    do: [
      Costs.amount(budget.limit, 2),
      Costs.amount(budget.spent_month, 6),
      Atom.to_string(budget.status)
    ]

  defp csv_field(field) do
    if String.contains?(field, [",", "\"", "\n"]) do
      "\"" <> String.replace(field, "\"", "\"\"") <> "\""
    else
      field
    end
  end

  defp blank(nil), do: nil
  defp blank(""), do: nil
  defp blank(value), do: value
end
