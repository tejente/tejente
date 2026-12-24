defmodule TejenteWeb.AdminAiCostsLive do
  @moduledoc """
  AI costs of the instance (ADR-048): what every network spends on OpenRouter, by
  model, function, member and key; the monthly budget of each network is set here. Only the
  instance admin gets in (`knowledge.ai_cost.read`); the detail of one network is read with the
  network scope, never across it.
  """
  use TejenteWeb, :live_view

  alias Tejente.Knowledge.Shared.Application.{AiCosts, ClearAiBudget, SetAiBudget}
  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Networks.Networks.Application.ListNetworks
  alias TejenteWeb.{Cajetin, Costs}

  @range_values ["today", "week", "days30", "month"]
  @range_names %{"today" => :today, "week" => :week, "days30" => :days30, "month" => :month}

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(
       page_title: gettext("AI costs"),
       range: :month,
       model: nil,
       selected: :initial,
       editing: nil,
       clearing: nil,
       budget_error: nil,
       info: nil
     )
     |> load()}
  end

  @impl true
  def handle_event("range", %{"range" => range}, socket) do
    case Map.fetch(@range_names, range) do
      {:ok, value} -> {:noreply, socket |> assign(range: value, info: nil) |> load()}
      :error -> {:noreply, socket}
    end
  end

  def handle_event("filter", %{"network" => network}, socket) do
    selected = if network in [nil, ""], do: :all, else: network
    {:noreply, socket |> assign(selected: selected, info: nil) |> load()}
  end

  def handle_event("filter", %{"model" => model}, socket) do
    {:noreply, socket |> assign(model: blank(model), info: nil) |> load()}
  end

  def handle_event("refresh", _params, socket),
    do: {:noreply, socket |> assign(info: gettext("Updated."), budget_error: nil) |> load()}

  def handle_event("edit_budget", %{"network" => id}, socket),
    do: {:noreply, assign(socket, editing: id, clearing: nil, budget_error: nil, info: nil)}

  def handle_event("cancel_budget", _params, socket),
    do: {:noreply, assign(socket, editing: nil, clearing: nil, budget_error: nil)}

  def handle_event("save_budget", %{"budget" => b}, socket) do
    with {:ok, limit} <- amount(b["limit"]),
         {:ok, alert} <- alert(b["alert"]),
         {:ok, _budget} <-
           SetAiBudget.run(%{
             actor: socket.assigns.current_actor,
             network: b["network"],
             monthly_limit: limit,
             alert_at: alert
           }) do
      {:noreply,
       socket
       |> assign(editing: nil, clearing: nil, budget_error: nil, info: gettext("Budget saved."))
       |> load()}
    else
      {:error, :invalid_limit} ->
        {:noreply,
         assign(socket, budget_error: gettext("The limit must be a number greater than 0."))}

      {:error, :invalid_alert_at} ->
        {:noreply,
         assign(socket, budget_error: gettext("The alert must be between 0 and 100 %."))}

      {:error, {:forbidden, _}} ->
        {:noreply, assign(socket, budget_error: gettext("You are not allowed to set budgets."))}

      {:error, _} ->
        {:noreply, assign(socket, budget_error: gettext("The budget could not be saved."))}
    end
  end

  def handle_event("ask_clear", %{"network" => id}, socket),
    do: {:noreply, assign(socket, clearing: id, budget_error: nil)}

  def handle_event("cancel_clear", _params, socket), do: {:noreply, assign(socket, clearing: nil)}

  def handle_event("clear_budget", %{"network" => id}, socket) do
    case ClearAiBudget.run(%{actor: socket.assigns.current_actor, network: id}) do
      :ok ->
        {:noreply,
         socket
         |> assign(
           editing: nil,
           clearing: nil,
           budget_error: nil,
           info: gettext("Budget removed.")
         )
         |> load()}

      {:error, _} ->
        {:noreply, assign(socket, budget_error: gettext("The budget could not be removed."))}
    end
  end

  defp load(socket) do
    actor = socket.assigns.current_actor
    filters = %{range: socket.assigns.range, model: socket.assigns.model}

    case AiCosts.report(actor, filters) do
      {:ok, report} ->
        networks = networks(actor)
        rows = rows(networks, report)
        selected = selection(socket.assigns.selected, rows)
        detail = detail(actor, selected, filters)
        series = if(detail, do: Costs.day_series(detail.days, detail.range), else: [])

        assign(socket,
          report: report,
          rows: rows,
          selected: selected,
          detail: detail,
          detail_name: name_of(rows, selected),
          series: series,
          series_max: Costs.max_cost(series),
          alerts: Enum.filter(rows, &(&1.budget && &1.budget.status in [:warn, :over]))
        )

      {:error, _} ->
        assign(socket,
          report: empty_report(),
          rows: [],
          selected: nil,
          detail: nil,
          detail_name: nil,
          series: [],
          series_max: 0,
          alerts: [],
          budget_error: gettext("You are not allowed to see the costs of the instance.")
        )
    end
  end

  defp networks(actor) do
    case ListNetworks.run(%{actor: actor}) do
      {:ok, networks} -> networks
      {:error, _} -> []
    end
  end

  # One row per network of the instance, plus networks that only appear in the log (deleted ones)
  # and the instance's own calls.
  defp rows(networks, report) do
    spent = Map.new(report.networks, &{&1.network_id, &1})
    budgets = Map.new(report.budgets, &{&1.network_id, &1})
    total = Costs.by_instance(report.totals)

    rows =
      for network <- networks, network.status != :deleted do
        row(network.id, network.name, network.status, network.members, spent, budgets, total)
      end

    known = MapSet.new(networks, & &1.id)

    orphans =
      for spend <- report.networks,
          spend.network_id != nil,
          not MapSet.member?(known, spend.network_id) do
        row(spend.network_id, gettext("Deleted network"), :deleted, 0, spent, budgets, total)
      end

    instance =
      case Enum.find(report.networks, &is_nil(&1.network_id)) do
        nil ->
          []

        _spend ->
          [row(nil, gettext("Instance (no network)"), :instance, 0, spent, budgets, total)]
      end

    Enum.sort_by(rows ++ orphans, & &1.spend.cost, {:desc, Decimal}) ++ instance
  end

  defp row(id, name, status, members, spent, budgets, total) do
    spend = Map.get(spent, id, empty_spend())
    budget = Map.get(budgets, id)

    %{
      id: id,
      name: name,
      status: status,
      members: members,
      spend: spend,
      budget: budget,
      share: share(Costs.by_instance(spend), total),
      deleted?: status == :deleted
    }
  end

  defp empty_spend do
    %{
      cost: Decimal.new(0),
      own_key_cost: Decimal.new(0),
      calls: 0,
      prompt_tokens: 0,
      completion_tokens: 0,
      errors: 0,
      missing_cost: 0
    }
  end

  defp selection(:all, _rows), do: :all
  defp selection(:initial, rows), do: top(rows)
  defp selection(nil, rows), do: top(rows)
  defp selection(id, rows), do: if(Enum.any?(rows, &(&1.id == id)), do: id, else: top(rows))

  defp top(rows) do
    case Enum.find(rows, &(&1.id != nil and Decimal.compare(&1.spend.cost, 0) == :gt)) do
      nil -> nil
      row -> row.id
    end
  end

  defp detail(_actor, :all, _filters), do: nil
  defp detail(_actor, nil, _filters), do: nil

  defp detail(actor, id, filters) when is_binary(id) do
    case AiCosts.report_network(actor, Scope.new(id), filters) do
      {:ok, detail} -> detail
      {:error, _} -> nil
    end
  end

  defp name_of(_rows, :all), do: nil
  defp name_of(_rows, nil), do: nil

  defp name_of(rows, id),
    do: Enum.find_value(rows, gettext("Network %{id}", id: id), &(&1.id == id && &1.name))

  defp share(cost, total) do
    if Decimal.compare(total, 0) == :gt, do: Decimal.div(cost, total), else: Decimal.new(0)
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
      networks: [],
      budgets: [],
      models: [],
      operations: [],
      days: [],
      recent: [],
      actors: [],
      keys: [],
      budget: nil
    }
  end

  defp blank(nil), do: nil
  defp blank(""), do: nil
  defp blank(value), do: value

  # "15,00" and "15.00" are the same amount.
  defp amount(value) do
    text = value |> to_string() |> String.trim() |> String.replace(",", ".")

    case Float.parse(text) do
      {number, ""} when number > 0 -> {:ok, number}
      _ -> {:error, :invalid_limit}
    end
  end

  # The form takes a percentage (80); the budget stores a fraction (0.8).
  defp alert(value) do
    case Float.parse(value |> to_string() |> String.trim()) do
      {percent, ""} when percent > 0 and percent <= 100 -> {:ok, percent / 100}
      _ -> {:error, :invalid_alert_at}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.instance flash={@flash} active={:costs} {header_assigns(assigns)}>
      <Cajetin.page_header
        title={gettext("AI costs of the instance")}
        intro={
          gettext(
            "Each call to OpenRouter is recorded with its network, its model, who made it and with which key. The amounts are the provider's, in USD."
          )
        }
      >
        <:actions>
          <span class="cj-small">{gettext("Budgets per calendar month in Europe/Madrid")}</span>
          <button class="cj-btn" type="button" phx-click="refresh">{gettext("Refresh")}</button>
        </:actions>
      </Cajetin.page_header>

      <Cajetin.notice :if={@info} kind={:ok}>✓ {@info}</Cajetin.notice>
      <Cajetin.notice :if={@budget_error} kind={:error}>! {@budget_error}</Cajetin.notice>

      <Cajetin.notice :if={@alerts != []} kind={:warn}>
        <div :for={row <- @alerts}>{alert_text(row)}</div>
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
              phx-value-range={value}
            >
              {range_label(value)}
            </button>
          </div>
        </div>
        <div class="cj-field">
          <label for="costs-network">{gettext("Network")}</label>
          <select id="costs-network" name="network" phx-change="filter">
            <option value="" selected={@selected in [nil, :all]}>
              {gettext("All networks")}
            </option>
            <option :for={row <- @rows} :if={row.id} value={row.id} selected={@selected == row.id}>
              {row.name}
            </option>
          </select>
        </div>
        <div class="cj-field">
          <label for="costs-model">{gettext("Model")}</label>
          <select id="costs-model" name="model" phx-change="filter">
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
        <div class="cj-actions">
          <a class="cj-btn cj-btn-quiet" href={"/admin/ai-costs.csv?" <> csv_query(@range, @model)}>
            {gettext("Export CSV")}
          </a>
        </div>
      </div>

      <div class="cj-strip" style="border: 2px solid var(--cj-ink); background: #fff">
        <div class="cj-cell">
          <div class="cj-metric">
            <span id="instance-spend" class="cj-metric-value">
              {Costs.money(Costs.by_instance(@report.totals))}
            </span>
            <span class="cj-metric-label">{gettext("Spend in the period")}</span>
            <span class="cj-small">{Costs.range_label(@report.range)}</span>
            <span :if={Costs.own_key?(@report.totals)} id="own-keys-spend" class="cj-small">
              {gettext("Apart, %{own} paid by networks with their own key",
                own: Costs.money(@report.totals.own_key_cost)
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
            <span class="cj-metric-value">{Costs.tokens(
              @report.totals.prompt_tokens + @report.totals.completion_tokens
            )}</span>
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
            <span class="cj-small">
              {if Costs.own_key?(@report.totals),
                do: gettext("per call, whoever pays it"),
                else: gettext("per call")}
            </span>
          </div>
        </div>
      </div>

      <div class="cj-table-wrap">
        <table class="cj-table">
          <thead>
            <tr>
              <th>{gettext("Network")}</th>
              <th class="cj-num">{gettext("Spend")}</th>
              <th class="cj-num cj-col-secondary">{gettext("% of the total")}</th>
              <th class="cj-num">{gettext("Calls")}</th>
              <th class="cj-num cj-col-secondary">{gettext("Tokens")}</th>
              <th>{gettext("Monthly budget")}</th>
              <th>{gettext("Actions")}</th>
            </tr>
          </thead>
          <tbody>
            <%= for row <- @rows do %>
              <tr data-network={row.id || "instance"}>
                <td>
                  <span class="font-bold">{row.name}</span><br />
                  <span class="cj-label">
                    <%= cond do %>
                      <% row.status == :instance -> %>
                        {gettext("probe and operator")}
                      <% row.status == :deleted -> %>
                        {gettext("deleted network")}
                      <% true -> %>
                        {row.id} · {ngettext("%{count} member", "%{count} members", row.members)} · {row.status}
                    <% end %>
                  </span>
                </td>
                <td class="cj-num">
                  <strong>{Costs.money(Costs.by_instance(row.spend))}</strong>
                  <span :if={Costs.own_key?(row.spend)} class="cj-label">
                    <br />{gettext("+ %{own} with its own key",
                      own: Costs.money(row.spend.own_key_cost)
                    )}
                  </span>
                </td>
                <td class="cj-num cj-col-secondary">{Costs.percent(row.share)}</td>
                <td class="cj-num">{Costs.number(row.spend.calls)}</td>
                <td class="cj-num cj-col-secondary">
                  {Costs.tokens(row.spend.prompt_tokens + row.spend.completion_tokens)}
                </td>
                <td>
                  <div :if={row.budget} class="cj-budget">
                    <div class="cj-budget-track">
                      <div
                        class={["cj-budget-fill", row.budget.status != :ok && "is-warn"]}
                        style={"width: #{Costs.width(row.budget.spent_month, row.budget.limit)}%"}
                      >
                      </div>
                    </div>
                    <div class={["cj-budget-note", row.budget.status != :ok && "is-warn"]}>
                      {if row.budget.status != :ok, do: "! "}{Costs.percent(row.budget.share)} · {gettext(
                        "%{spent} of %{limit}",
                        spent: Costs.money(row.budget.spent_month),
                        limit: Costs.money(row.budget.limit)
                      )}
                    </div>
                  </div>
                  <span :if={!row.budget && row.status == :instance} class="cj-small">
                    {gettext("It is not given a budget")}
                  </span>
                  <span :if={!row.budget && row.status != :instance} class="cj-small">
                    {gettext("No budget")}
                  </span>
                </td>
                <td>
                  <button
                    :if={!row.deleted? && row.status != :instance}
                    type="button"
                    class="cj-btn cj-btn-quiet"
                    phx-click="edit_budget"
                    phx-value-network={row.id}
                  >
                    {if row.budget, do: gettext("Edit"), else: gettext("Set")}
                  </button>
                  <span :if={row.status == :instance}>—</span>
                </td>
              </tr>

              <tr :if={@editing == row.id && row.status != :instance}>
                <td colspan="7" class="cj-cost-editor">
                  <.form
                    for={%{}}
                    as={:budget}
                    id={"budget-#{row.id}"}
                    phx-submit="save_budget"
                    style="display: contents"
                  >
                    <input type="hidden" name="budget[network]" value={row.id} />
                    <h3>{gettext("Budget of %{name}", name: row.name)}</h3>
                    <span class="cj-small">
                      {gettext(
                        "Calendar month in Europe/Madrid. The alert does not block calls; the spend of the budget does not depend on the period chosen above."
                      )}
                    </span>
                    <div class="cj-cost-editor-row">
                      <Cajetin.field
                        id={"limit-#{row.id}"}
                        name="budget[limit]"
                        label={gettext("Monthly limit (USD)")}
                        value={row.budget && Costs.decimal_input(row.budget.limit)}
                        placeholder="15,00"
                      />
                      <Cajetin.field
                        id={"alert-#{row.id}"}
                        name="budget[alert]"
                        label={gettext("Alert at (%)")}
                        type="number"
                        min="1"
                        max="100"
                        step="1"
                        value={row.budget && Costs.percent_input(row.budget.alert_at)}
                        placeholder="80"
                      />
                      <div class="cj-actions">
                        <button class="cj-btn" type="submit">{gettext("Save")}</button>
                        <button
                          :if={row.budget}
                          class="cj-btn cj-btn-quiet"
                          type="button"
                          phx-click="ask_clear"
                          phx-value-network={row.id}
                        >
                          {gettext("Remove budget")}
                        </button>
                        <button class="cj-btn cj-btn-quiet" type="button" phx-click="cancel_budget">
                          {gettext("Cancel")}
                        </button>
                      </div>
                    </div>
                    <div :if={row.budget} class="cj-cost-editor-foot">
                      <span>
                        {gettext("Spent this month:")}
                        <strong>{Costs.money(row.budget.spent_month)}</strong>
                        · {Costs.percent(row.budget.share)} · {Costs.budget_word(row.budget.status)}
                      </span>
                      <span>{updated_by(row.budget, @current_actor)}</span>
                    </div>
                  </.form>

                  <div :if={@clearing == row.id} class="cj-notice cj-error" style="margin-top: 12px">
                    ! {gettext(
                      "The budget of %{name} is removed. The spend already made does not change.",
                      name: row.name
                    )}
                    <div style="display: flex; gap: 16px; margin-top: 8px">
                      <button
                        class="cj-btn cj-btn-danger"
                        type="button"
                        phx-click="clear_budget"
                        phx-value-network={row.id}
                      >
                        {gettext("Remove")}
                      </button>
                      <button class="cj-btn cj-btn-quiet" type="button" phx-click="cancel_clear">
                        {gettext("Cancel")}
                      </button>
                    </div>
                  </div>
                </td>
              </tr>
            <% end %>
          </tbody>
        </table>
        <div class="cj-small" style="padding: 10px 16px; border-top: 1px solid var(--cj-ink)">
          {gettext(
            "The spend of the instance is not shared among networks: these are calls without a network (probe, operator)."
          )}
        </div>
      </div>

      <section :if={@detail} class="cj-card">
        <div class="cj-cost-head">
          <div>
            <h2>{@detail_name}</h2>
            <span class="cj-small">
              {Costs.range_label(@detail.range)} · {Costs.calls(@detail.totals.calls)}
              <span :if={Costs.own_key?(@detail.totals)}>
                · {gettext("%{own} with the network's key · %{instance} with the instance's",
                  own: Costs.money(@detail.totals.own_key_cost),
                  instance: Costs.money(Costs.by_instance(@detail.totals))
                )}
              </span>
            </span>
          </div>
          <span class="cj-small">{gettext("Detail of the selected network")}</span>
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

            <div :if={@detail.budget} class="cj-budget-line">
              <span class="cj-label" style="white-space: nowrap">
                {gettext("Monthly budget")}
              </span>
              <div class="cj-budget-track">
                <div
                  class={["cj-budget-fill", @detail.budget.status != :ok && "is-warn"]}
                  style={"width: #{Costs.width(@detail.budget.spent_month, @detail.budget.limit)}%"}
                >
                </div>
              </div>
              <span class="cj-small" style="white-space: nowrap">
                {Costs.percent(@detail.budget.share)} · {gettext("%{spent} of %{limit}",
                  spent: Costs.money(@detail.budget.spent_month),
                  limit: Costs.money(@detail.budget.limit)
                )}
              </span>
            </div>

            <h3 class="cj-cost-title" style="margin-top: 18px">
              {gettext("By function")}
            </h3>
            <div class="cj-cost-rows">
              <div :for={operation <- Enum.take(@detail.operations, 6)} class="cj-cost-row">
                <div class="cj-cost-label">
                  <span class="cj-cost-name">{Costs.operation_label(operation.operation)}</span>
                  <span class="cj-cost-meta">
                    {Costs.calls(operation.calls)}
                  </span>
                  <div class="cj-cost-mini">
                    <i style={"width: #{Costs.width(operation.cost, operation_max(@detail.operations))}%"}></i>
                  </div>
                </div>
                <b>{Costs.money(operation.cost)}</b>
              </div>
            </div>
          </div>

          <div class="cj-cost-col">
            <h3 class="cj-cost-title">{gettext("By member")}</h3>
            <div class="cj-cost-rows">
              <div :for={actor <- @detail.actors} class="cj-cost-row">
                <div class="cj-cost-label">
                  <span class="cj-cost-name">{Costs.actor_label(actor.actor_id)}</span>
                  <span class="cj-cost-meta">
                    {Costs.calls(actor.calls)} · {gettext("%{tokens} tokens",
                      tokens: Costs.tokens(actor.prompt_tokens)
                    )}
                  </span>
                  <div class="cj-cost-mini">
                    <i style={"width: #{Costs.width(actor.cost, actor_max(@detail.actors))}%"}></i>
                  </div>
                </div>
                <b>{Costs.money(actor.cost)}</b>
              </div>
            </div>

            <h3 class="cj-cost-title" style="margin-top: 18px">
              {gettext("By key")}
            </h3>
            <div class="cj-cost-rows">
              <div :for={key <- @detail.keys} class="cj-cost-row">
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
                    <i style={"width: #{Costs.width(key.cost, key_max(@detail.keys))}%"}></i>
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
          <span class="cj-small">{gettext("of the selected network")}</span>
        </div>
        <div :if={@detail} class="cj-table-wrap" style="margin-top: 8px">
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
              <tr :for={call <- @detail.recent}>
                <td>{Costs.at_time(call.at, @detail.range.timezone)}</td>
                <td>{Costs.actor_label(call.actor_id)}</td>
                <td class={[call.api_key_id && "font-mono"]}>{Costs.key_label(call)}</td>
                <td>{Costs.operation_label(call.operation)}</td>
                <td class="cj-num">
                  {Costs.number(call.prompt_tokens)} / {Costs.number(call.completion_tokens)}
                </td>
                <td class="cj-num">{Costs.money(call.cost, 5)}</td>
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
          <div :if={@detail.recent == []} class="cj-empty">
            {gettext("No calls in the period.")}
          </div>
        </div>
        <div :if={!@detail} class="cj-card cj-empty">
          {gettext("Pick a network to see its detail, or leave “All” to see only the summary.")}
        </div>
      </section>
    </Layouts.instance>
    """
  end

  defp alert_text(row) do
    if row.budget.status == :over do
      gettext("%{name} has gone over its monthly budget: %{spent} of %{limit}.",
        name: row.name,
        spent: Costs.money(row.budget.spent_month),
        limit: Costs.money(row.budget.limit)
      )
    else
      gettext("%{name} has passed %{percent} of its budget: %{spent} of %{limit}.",
        name: row.name,
        percent: Costs.percent(row.budget.alert_at),
        spent: Costs.money(row.budget.spent_month),
        limit: Costs.money(row.budget.limit)
      )
    end
  end

  defp average(%{cost: cost, calls: calls}) when calls > 0, do: Decimal.div(cost, calls)
  defp average(_totals), do: Decimal.new(0)

  defp operation_max(rows), do: Costs.max_cost(rows)
  defp actor_max(rows), do: Costs.max_cost(rows)
  defp key_max(rows), do: Costs.max_cost(rows)

  defp csv_query(range, nil), do: "range=#{range}"
  defp csv_query(range, model), do: "range=#{range}&model=#{URI.encode_www_form(model)}"

  defp range_values, do: @range_values

  defp range_label("today"), do: gettext("Today")
  defp range_label("week"), do: gettext("7 days")
  defp range_label("days30"), do: gettext("30 days")
  defp range_label("month"), do: gettext("This month")

  defp range_atom(value), do: Map.fetch!(@range_names, value)

  defp updated_by(%{updated_by: id}, actor) do
    if Tejente.Shared.Actor.principal_id(actor) == id do
      gettext("Set by you")
    else
      gettext("Set by the instance")
    end
  end
end
