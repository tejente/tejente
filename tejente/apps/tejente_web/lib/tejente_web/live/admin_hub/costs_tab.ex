defmodule TejenteWeb.AdminHub.CostsTab do
  @moduledoc """
  AI costs of a network (ADR-048), for its admin: what the network spends on OpenRouter, by
  function, member and key, and how it is doing against the monthly budget the instance set.
  Read-only: a budget is set by the instance admin. It is a tab of the admin hub (AH1), which sits inside
  `NetScope :admin`, and every query carries the network, so no other network's rows can appear.
  """
  use TejenteWeb, :live_component

  alias Tejente.Knowledge.Shared.Application.AiCosts
  alias TejenteWeb.{Cajetin, Costs}

  @range_values ["today", "week", "days30", "month"]
  @range_names %{"today" => :today, "week" => :week, "days30" => :days30, "month" => :month}

  @impl true
  def update(assigns, socket) do
    socket = assign(socket, assigns)

    socket =
      if Map.has_key?(socket.assigns, :report),
        do: socket,
        else: assign(socket, range: :month, model: nil, info: nil)

    {:ok, load(socket)}
  end

  @impl true
  def handle_event("range", %{"range" => range}, socket) do
    case Map.fetch(@range_names, range) do
      {:ok, value} -> {:noreply, socket |> assign(range: value, info: nil) |> load()}
      :error -> {:noreply, socket}
    end
  end

  def handle_event("filter", %{"model" => model}, socket),
    do: {:noreply, socket |> assign(model: blank(model), info: nil) |> load()}

  def handle_event("refresh", _params, socket),
    do: {:noreply, socket |> assign(info: gettext("Updated.")) |> load()}

  defp load(socket) do
    filters = %{range: socket.assigns.range, model: socket.assigns.model}

    case AiCosts.report_network(socket.assigns.current_actor, socket.assigns.scope, filters) do
      {:ok, report} ->
        series = Costs.day_series(report.days, report.range)

        assign(socket,
          report: report,
          series: series,
          series_max: Costs.max_cost(series)
        )

      {:error, _} ->
        assign(socket,
          report: empty_report(),
          series: [],
          series_max: 0,
          info: nil
        )
    end
  end

  defp empty_report do
    %{
      range: AiCosts.window(%{range: :month}),
      totals: %{
        cost: Decimal.new(0),
        own_key_cost: Decimal.new(0),
        calls: 0,
        prompt_tokens: 0,
        completion_tokens: 0,
        errors: 0,
        missing_cost: 0
      },
      models: [],
      operations: [],
      days: [],
      recent: [],
      actors: [],
      keys: [],
      budget: nil
    }
  end

  defp payer("network"), do: gettext("paid by the network")
  defp payer(_instance), do: gettext("paid by the instance")

  defp blank(nil), do: nil
  defp blank(""), do: nil
  defp blank(value), do: value

  defp average(%{cost: cost, calls: calls}) when calls > 0, do: Decimal.div(cost, calls)
  defp average(_totals), do: Decimal.new(0)

  defp operation_max(rows), do: Costs.max_cost(rows)
  defp actor_max(rows), do: Costs.max_cost(rows)
  defp key_max(rows), do: Costs.max_cost(rows)

  defp range_values, do: @range_values

  defp range_label("today"), do: gettext("Today")
  defp range_label("week"), do: gettext("7 days")
  defp range_label("days30"), do: gettext("30 days")
  defp range_label("month"), do: gettext("This month")

  defp range_atom(value), do: Map.fetch!(@range_names, value)

  @impl true
  def render(assigns) do
    ~H"""
    <div id="costs">
      <Cajetin.page_header
        level={2}
        title={gettext("AI costs")}
        intro={
          gettext(
            "What this network spends on OpenRouter: language model and embeddings, who made each call and with which key. It does not include other networks or the calls of the instance."
          )
        }
      >
        <:actions>
          <span class="cj-small">{gettext("Budget per calendar month in Europe/Madrid")}</span>
          <button class="cj-btn" type="button" phx-click="refresh" phx-target={@myself}>
            {gettext("Refresh")}
          </button>
        </:actions>
      </Cajetin.page_header>

      <Cajetin.notice :if={@info} kind={:ok}>✓ {@info}</Cajetin.notice>

      <Cajetin.notice
        :if={@report.budget && @report.budget.status in [:warn, :over]}
        kind={:warn}
      >
        <%= if @report.budget.status == :over do %>
          ! {gettext("This network has gone over its monthly budget: %{spent} of %{limit}.",
            spent: Costs.money(@report.budget.spent_month),
            limit: Costs.money(@report.budget.limit)
          )}
        <% else %>
          ! {gettext("This network has passed %{percent} of its budget: %{spent} of %{limit}.",
            percent: Costs.percent(@report.budget.alert_at),
            spent: Costs.money(@report.budget.spent_month),
            limit: Costs.money(@report.budget.limit)
          )}
        <% end %>
      </Cajetin.notice>

      <div class="cj-toolbar">
        <div class="cj-field" style="flex: 0 1 auto">
          <label>{gettext("Period")}</label>
          <div class="cj-tabs" role="group" aria-label={gettext("Period")}>
            <button
              :for={value <- range_values()}
              type="button"
              class="cj-tab"
              aria-selected={@range == range_atom(value)}
              phx-click="range"
              phx-target={@myself}
              phx-value-range={value}
            >
              {range_label(value)}
            </button>
          </div>
        </div>
        <div class="cj-field" style="flex: 0 1 260px">
          <label for="costs-model">{gettext("Model")}</label>
          <select id="costs-model" name="model" phx-change="filter" phx-target={@myself}>
            <option value="">{gettext("All models")}</option>
            <option
              :for={model <- @report.models}
              value={model.model}
              selected={@model == model.model}
            >
              {model.model}
            </option>
          </select>
        </div>
      </div>

      <div class="cj-strip" style="border: 2px solid var(--cj-ink); background: #fff">
        <div class="cj-cell">
          <div class="cj-metric">
            <span class="cj-metric-value">{Costs.money(@report.totals.cost)}</span>
            <span class="cj-metric-label">{gettext("Spend in the period")}</span>
            <span class="cj-small">{Costs.range_label(@report.range)}</span>
            <span :if={Costs.own_key?(@report.totals)} id="costs-by-payer" class="cj-small">
              {gettext("%{own} with the network's key · %{instance} with the instance's",
                own: Costs.money(@report.totals.own_key_cost),
                instance: Costs.money(Costs.by_instance(@report.totals))
              )}
            </span>
          </div>
        </div>
        <div class="cj-cell">
          <div class="cj-metric">
            <span class="cj-metric-value">{Costs.number(@report.totals.calls)}</span>
            <span class="cj-metric-label">{gettext("Calls")}</span>
            <span class="cj-small">
              {gettext("%{failed} failed · %{missing} without cost",
                failed: @report.totals.errors,
                missing: @report.totals.missing_cost
              )}
            </span>
          </div>
        </div>
        <div class="cj-cell">
          <div class="cj-metric">
            <span class="cj-metric-value">
              {Costs.tokens(@report.totals.prompt_tokens + @report.totals.completion_tokens)}
            </span>
            <span class="cj-metric-label">{gettext("Tokens")}</span>
            <span class="cj-small">
              {gettext("%{input} in · %{output} out",
                input: Costs.tokens(@report.totals.prompt_tokens),
                output: Costs.tokens(@report.totals.completion_tokens)
              )}
            </span>
          </div>
        </div>
        <div class="cj-cell">
          <div class="cj-metric">
            <span class="cj-metric-value">{Costs.money(average(@report.totals), 4)}</span>
            <span class="cj-metric-label">{gettext("Average cost")}</span>
            <span class="cj-small">{gettext("per call")}</span>
          </div>
        </div>
      </div>

      <section class="cj-card">
        <div class="cj-cost-head">
          <div>
            <h2>{gettext("Spend, functions and people responsible")}</h2>
            <span class="cj-small">{Costs.range_label(@report.range)} · {@network}</span>
          </div>
          <span class="cj-small">
            {Costs.calls(@report.totals.calls)}
          </span>
        </div>

        <div class="cj-cost-grid">
          <div class="cj-cost-col">
            <h3 class="cj-cost-title">{gettext("Spend per day")}</h3>
            <div class="cj-cost-bars" role="img" aria-label={gettext("Daily spend of the network")}>
              <div
                :for={day <- @series}
                class={["cj-cost-bar", day.weekend? && "is-weekend"]}
                style={"height: #{Costs.width(day.cost, @series_max)}%"}
                title={"#{day.date.day}: #{Costs.money(day.cost)}"}
              >
              </div>
            </div>
            <div class="cj-cost-days">
              <span :for={day <- @series}>{day.date.day}</span>
            </div>
            <div class="cj-cost-legend">
              <span><i></i>{gettext("weekday")}</span>
              <span><i class="is-weekend"></i>{gettext("weekend")}</span>
            </div>

            <div :if={@report.budget} class="cj-budget-line">
              <span class="cj-label" style="white-space: nowrap">
                {gettext("Monthly budget")}
              </span>
              <div class="cj-budget-track">
                <div
                  class={["cj-budget-fill", @report.budget.status != :ok && "is-warn"]}
                  style={"width: #{Costs.width(@report.budget.spent_month, @report.budget.limit)}%"}
                >
                </div>
              </div>
              <span class="cj-small" style="white-space: nowrap">
                {Costs.percent(@report.budget.share)} · {gettext("%{spent} of %{limit}",
                  spent: Costs.money(@report.budget.spent_month),
                  limit: Costs.money(@report.budget.limit)
                )}
              </span>
            </div>
            <p :if={@report.budget && Costs.own_key?(@report.totals)} class="cj-small">
              {gettext("The budget counts only what the instance pays.")}
            </p>

            <h3 class="cj-cost-title" style="margin-top: 18px">
              {gettext("By function")}
            </h3>
            <div class="cj-cost-rows">
              <div :for={operation <- Enum.take(@report.operations, 6)} class="cj-cost-row">
                <div class="cj-cost-label">
                  <span class="cj-cost-name">{Costs.operation_label(operation.operation)}</span>
                  <span class="cj-cost-meta">
                    {Costs.calls(operation.calls)}
                  </span>
                  <div class="cj-cost-mini">
                    <i style={"width: #{Costs.width(operation.cost, operation_max(@report.operations))}%"}></i>
                  </div>
                </div>
                <b>{Costs.money(operation.cost)}</b>
              </div>
            </div>
          </div>

          <div class="cj-cost-col">
            <h3 class="cj-cost-title">{gettext("By member")}</h3>
            <div class="cj-cost-rows">
              <div :for={actor <- @report.actors} class="cj-cost-row">
                <div class="cj-cost-label">
                  <span class="cj-cost-name">{Costs.actor_label(actor.actor_id)}</span>
                  <span class="cj-cost-meta">
                    {Costs.calls(actor.calls)} · {gettext(
                      "%{tokens} tokens",
                      tokens: Costs.tokens(actor.prompt_tokens)
                    )}
                  </span>
                  <div class="cj-cost-mini">
                    <i style={"width: #{Costs.width(actor.cost, actor_max(@report.actors))}%"}></i>
                  </div>
                </div>
                <b>{Costs.money(actor.cost)}</b>
              </div>
            </div>

            <h3 class="cj-cost-title" style="margin-top: 18px">
              {gettext("By key")}
            </h3>
            <div class="cj-cost-rows">
              <div :for={key <- @report.keys} class="cj-cost-row">
                <div class="cj-cost-label">
                  <span class={[
                    "cj-cost-name",
                    key.api_key_id && "font-mono",
                    !key.api_key_id && "font-bold"
                  ]}>
                    {Costs.key_label(key)}
                  </span>
                  <span class="cj-cost-meta">
                    {Costs.calls(key.calls)}
                  </span>
                  <div class="cj-cost-mini">
                    <i style={"width: #{Costs.width(key.cost, key_max(@report.keys))}%"}></i>
                  </div>
                </div>
                <b>{Costs.money(key.cost)}</b>
              </div>
            </div>

            <p class="cj-small" style="margin-top: 14px">
              {gettext(
                "A member can spend with their session and with several keys. A key is shown by its name; never its secret."
              )}
            </p>
          </div>
        </div>
      </section>

      <section>
        <div class="cj-section-head">
          <h2 style="font-size: 17px">{gettext("Latest calls")}</h2>
          <span class="cj-small">{gettext("only of this network")}</span>
        </div>
        <div class="cj-table-wrap" style="margin-top: 8px">
          <table class="cj-table">
            <thead>
              <tr>
                <th>{gettext("Time")}</th>
                <th>{gettext("Who")}</th>
                <th>{gettext("Key")}</th>
                <th>{gettext("Function")}</th>
                <th class="cj-num">{gettext("Tokens")}</th>
                <th class="cj-num">{gettext("Cost")}</th>
                <th>{gettext("Status")}</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={call <- @report.recent}>
                <td>{Costs.at_time(call.at, @report.range.timezone)}</td>
                <td>{Costs.actor_label(call.actor_id)}</td>
                <td class={[call.api_key_id && "font-mono"]}>{Costs.key_label(call)}</td>
                <td>{Costs.operation_label(call.operation)}</td>
                <td class="cj-num">
                  {Costs.number(call.prompt_tokens)} / {Costs.number(call.completion_tokens)}
                </td>
                <td class="cj-num">
                  {Costs.money(call.cost, 5)}
                  <span :if={Costs.own_key?(@report.totals)} class="cj-label">
                    <br />{payer(call.key_source)}
                  </span>
                </td>
                <td>
                  <span class={[
                    "cj-mark",
                    call.status == "ok" && "cj-active",
                    call.status != "ok" && "cj-error"
                  ]}>
                    {if call.status == "ok", do: "✓ ok", else: "! error"}
                  </span>
                </td>
              </tr>
            </tbody>
          </table>
          <div :if={@report.recent == []} class="cj-empty">
            {gettext("No calls in the period.")}
          </div>
        </div>
      </section>
    </div>
    """
  end
end
