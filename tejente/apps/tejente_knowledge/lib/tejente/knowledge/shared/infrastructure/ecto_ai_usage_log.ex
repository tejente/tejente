defmodule Tejente.Knowledge.Shared.Infrastructure.EctoAiUsageLog do
  @moduledoc """
  The PostgreSQL side of AI metering (ADR-048): append-only rows and the reports of the two panels.
  A tenant row is written with its network (`Sql.run`, under RLS); an instance call — the embedding
  probe — has no network. A call paid with an AI credit also adds its cost to the counter of its UTC month, in the
  same transaction as its row (AIK8). The instance report reads every network through the instance policy, as
  the startup embedding check does; the network report never leaves its own rows.
  """
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.AiUsage

  alias Tejente.Knowledge.Shared.Domain.{AiBudget, Scope}
  alias Tejente.Knowledge.Shared.Infrastructure.{Repo, Sql}

  @insert """
  INSERT INTO knowledge.ai_usage_log
    (network_id, at, actor_id, api_key_id, api_key_name, kind, operation, model,
     prompt_tokens, completion_tokens, total_tokens, cached_tokens, cost, cost_source,
     is_byok, latency_ms, status, error, openrouter_id, meta,
     document_id, document_version, job_id, area, key_source, ai_credit)
  VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14, $15, $16, $17, $18,
          $19, $20::jsonb, $21, $22, $23, $24, $25, $26)
  """

  @add_to_month """
  INSERT INTO knowledge.ai_credit_months AS m (month, spent_usd, updated_at)
  VALUES ($1, $2, $3)
  ON CONFLICT (month) DO UPDATE
    SET spent_usd = m.spent_usd + EXCLUDED.spent_usd, updated_at = EXCLUDED.updated_at
  """

  @impl true
  def record(scope, entry) do
    params = [
      scope_network(scope),
      entry.at,
      entry[:actor_id],
      entry[:api_key_id],
      entry[:api_key_name],
      entry.kind,
      entry.operation,
      entry.model,
      entry[:prompt_tokens] || 0,
      entry[:completion_tokens] || 0,
      entry[:total_tokens] || 0,
      entry[:cached_tokens] || 0,
      entry.cost,
      entry.cost_source,
      entry[:is_byok] || false,
      entry[:latency_ms],
      entry.status,
      entry[:error],
      entry[:openrouter_id],
      JSON.encode!(entry[:meta] || %{}),
      entry[:document_id],
      entry[:document_version],
      entry[:job_id],
      entry[:area],
      Map.get(entry, :key_source, "instance"),
      entry[:ai_credit] == true
    ]

    insert(scope, entry, params)
    :ok
  end

  defp insert(nil, _entry, params), do: Sql.instance_run(@insert, params)
  defp insert(_scope, %{ai_credit: true} = entry, params), do: record_with_credit(params, entry)
  defp insert(_scope, _entry, params), do: Sql.run(@insert, params)

  defp record_with_credit(params, entry) do
    {:ok, _} =
      Repo.transaction(fn ->
        Sql.run(@insert, params)
        month = entry.at |> DateTime.to_date() |> Date.beginning_of_month()
        Sql.instance_run(@add_to_month, [month, entry.cost, entry.at])
      end)
  end

  @impl true
  def credit_spent(%Scope{} = scope, since) do
    [[cost]] =
      Sql.rows(
        """
        SELECT COALESCE(sum(cost), 0) FROM knowledge.ai_usage_log
        WHERE network_id = $1 AND at >= $2 AND ai_credit
        """,
        [scope.network_id, since]
      )

    decimal(cost)
  end

  @impl true
  def credits_spent(_scope, sinces) when map_size(sinces) == 0, do: %{}

  def credits_spent(_scope, sinces) do
    {networks, instants} = sinces |> Map.to_list() |> Enum.unzip()

    spent =
      """
      SELECT u.network_id, sum(u.cost) FROM knowledge.ai_usage_log u
      JOIN unnest($1::text[], $2::timestamptz[]) AS c (network_id, since)
        ON u.network_id = c.network_id AND u.at >= c.since
      WHERE u.ai_credit
      GROUP BY u.network_id
      """
      |> Sql.instance_rows([networks, instants])
      |> Map.new(fn [network, cost] -> {network, decimal(cost)} end)

    Map.new(networks, &{&1, Map.get(spent, &1, Decimal.new(0))})
  end

  @impl true
  def month_spent(_scope, month) do
    case Sql.instance_rows(
           "SELECT spent_usd FROM knowledge.ai_credit_months WHERE month = $1",
           [month]
         ) do
      [] -> Decimal.new(0)
      [[cost]] -> decimal(cost)
    end
  end

  @impl true
  def total(%Scope{} = scope, %{from: from, to: to} = f) do
    [[cost]] =
      Sql.rows(
        """
        SELECT COALESCE(sum(cost), 0) FROM knowledge.ai_usage_log
        WHERE network_id = $1 AND at >= $2 AND at <= $3 AND ($4::text IS NULL OR actor_id = $4)
        """,
        [scope.network_id, from, to, f[:actor_id]]
      )

    decimal(cost)
  end

  @impl true
  def cost_of(_scope, _column, []), do: %{}

  def cost_of(%Scope{} = scope, column, ids) when column in [:document_id, :job_id] do
    """
    SELECT #{column}, COALESCE(sum(cost), 0) FROM knowledge.ai_usage_log
    WHERE network_id = $1 AND #{column} = ANY($2)
    GROUP BY #{column}
    """
    |> Sql.rows([scope.network_id, ids])
    |> Map.new(fn [id, cost] -> {id, decimal(cost)} end)
  end

  # ── the cost of an import (AI8) ───────────────────────────────────────────────────────────

  @doc """
  What the calls of one document, one version of it or one area cost: `%{total, by_kind,
  by_operation}`. Only this network's rows, and only those that carry a document (AI7).
  `filter`: `document_id` and optional `version`, or `area`.
  """
  def document_cost(%Scope{} = scope, filter) do
    {where, params} = cost_filter(filter)
    base = [scope.network_id | params]

    total =
      Sql.rows(
        """
        SELECT COALESCE(sum(cost), 0), count(*), COALESCE(sum(prompt_tokens), 0),
               COALESCE(sum(completion_tokens), 0), count(*) FILTER (WHERE status = 'error')
        FROM knowledge.ai_usage_log
        WHERE network_id = $1 AND #{where}
        """,
        base
      )
      |> hd()
      |> cost_row()

    by_operation =
      Sql.rows(
        """
        SELECT kind, operation, COALESCE(sum(cost), 0), count(*), COALESCE(sum(prompt_tokens), 0),
               COALESCE(sum(completion_tokens), 0), count(*) FILTER (WHERE status = 'error')
        FROM knowledge.ai_usage_log
        WHERE network_id = $1 AND #{where}
        GROUP BY kind, operation
        ORDER BY sum(cost) DESC, operation
        """,
        base
      )
      |> Enum.map(fn [kind, operation | rest] ->
        Map.merge(%{kind: kind, operation: operation}, cost_row(rest))
      end)

    by_kind =
      by_operation
      |> Enum.group_by(& &1.kind)
      |> Map.new(fn {kind, rows} -> {kind, Enum.reduce(rows, empty_cost(), &add_cost/2)} end)

    %{total: total, by_kind: by_kind, by_operation: by_operation}
  end

  defp cost_filter(%{document_id: id} = f) when is_binary(id) do
    case f[:version] do
      nil -> {"document_id = $2", [id]}
      version -> {"document_id = $2 AND document_version = $3", [id, version]}
    end
  end

  defp cost_filter(%{area: area}) when is_binary(area),
    do: {"area = $2 AND job_id IS NOT NULL", [area]}

  @doc "What each import job cost: `%{job_id => %{cost, calls, by_kind}}`; jobs with no call are absent."
  def job_costs(%Scope{}, []), do: %{}

  def job_costs(%Scope{} = scope, job_ids) do
    Sql.rows(
      """
      SELECT job_id, kind, COALESCE(sum(cost), 0), count(*)
      FROM knowledge.ai_usage_log
      WHERE network_id = $1 AND job_id = ANY($2)
      GROUP BY job_id, kind
      """,
      [scope.network_id, job_ids]
    )
    |> Enum.group_by(&hd/1)
    |> Map.new(fn {job, rows} ->
      by_kind = Map.new(rows, fn [_, kind, cost, _] -> {kind, decimal(cost)} end)

      {job,
       %{
         cost: by_kind |> Map.values() |> Enum.reduce(Decimal.new(0), &Decimal.add/2),
         calls: rows |> Enum.map(&List.last/1) |> Enum.sum(),
         by_kind: by_kind
       }}
    end)
  end

  defp cost_row([cost, calls, prompt, completion, failed]),
    do: %{
      cost: decimal(cost),
      calls: calls,
      prompt_tokens: prompt,
      completion_tokens: completion,
      failed: failed
    }

  defp empty_cost, do: cost_row([0, 0, 0, 0, 0])

  defp add_cost(row, acc) do
    %{
      cost: Decimal.add(acc.cost, row.cost),
      calls: acc.calls + row.calls,
      prompt_tokens: acc.prompt_tokens + row.prompt_tokens,
      completion_tokens: acc.completion_tokens + row.completion_tokens,
      failed: acc.failed + row.failed
    }
  end

  # ── instance report (every network, plus rows without one) ────────────────────────────────

  @doc """
  Spend across every network between `from` and `to`. `cost` is everything, `own_key_cost` the part the networks paid
  with their own keys, and a budget counts only what the instance paid (AI5).
  """
  def report(f) do
    totals =
      Sql.instance_rows(
        """
        SELECT COALESCE(sum(cost), 0), count(*),
               COALESCE(sum(prompt_tokens), 0), COALESCE(sum(completion_tokens), 0),
               count(*) FILTER (WHERE status = 'error'),
               count(*) FILTER (WHERE cost_source = 'none'),
               COALESCE(sum(cost) FILTER (WHERE key_source = 'network'), 0)
        FROM knowledge.ai_usage_log
        WHERE at >= $1 AND at < $2 AND ($3::text IS NULL OR model = $3)
        """,
        [f.from, f.to, f.model]
      )
      |> Enum.map(&totals/1)

    networks =
      Sql.instance_rows(
        """
        SELECT network_id, COALESCE(sum(cost), 0), count(*),
               COALESCE(sum(prompt_tokens), 0), COALESCE(sum(completion_tokens), 0),
               count(*) FILTER (WHERE status = 'error'),
               count(*) FILTER (WHERE cost_source = 'none'),
               COALESCE(sum(cost) FILTER (WHERE key_source = 'network'), 0),
               max(at)
        FROM knowledge.ai_usage_log
        WHERE at >= $1 AND at < $2 AND ($3::text IS NULL OR model = $3)
        GROUP BY network_id
        ORDER BY sum(cost) DESC
        """,
        [f.from, f.to, f.model]
      )
      |> Enum.map(&network/1)

    %{
      range: range(f),
      totals: hd(totals),
      networks: networks,
      budgets: budgets(f),
      models: models(f),
      operations: operations(f),
      days: days(f),
      recent: recent(f),
      actors: [],
      keys: [],
      budget: nil
    }
  end

  # ── one network (the network admin's screen) ─────────────────────────────────────────────

  @doc "Spend of `scope`'s network between `from` and `to`, with members and keys."
  def report_network(%Scope{} = scope, f) do
    network = scope.network_id
    totals = network_totals(network, f)

    %{
      range: range(f),
      totals: totals,
      networks: [],
      budgets: [],
      models: network_models(network, f),
      operations: network_operations(network, f),
      days: network_days(network, f),
      recent: network_recent(network, f),
      actors: network_actors(network, f),
      keys: network_keys(network, f),
      budget: network_budget(network, f)
    }
  end

  defp network_totals(network, f) do
    Sql.rows(
      """
      SELECT COALESCE(sum(cost), 0), count(*),
             COALESCE(sum(prompt_tokens), 0), COALESCE(sum(completion_tokens), 0),
             count(*) FILTER (WHERE status = 'error'),
             count(*) FILTER (WHERE cost_source = 'none'),
               COALESCE(sum(cost) FILTER (WHERE key_source = 'network'), 0)
      FROM knowledge.ai_usage_log
      WHERE network_id = $1 AND at >= $2 AND at < $3 AND ($4::text IS NULL OR model = $4)
      """,
      [network, f.from, f.to, f.model]
    )
    |> Enum.map(&totals/1)
    |> hd()
  end

  defp network_models(network, f) do
    Sql.rows(
      """
      SELECT model, COALESCE(sum(cost), 0), count(*)
      FROM knowledge.ai_usage_log
      WHERE network_id = $1 AND at >= $2 AND at < $3 AND ($4::text IS NULL OR model = $4)
      GROUP BY model
      ORDER BY sum(cost) DESC
      """,
      [network, f.from, f.to, f.model]
    )
    |> Enum.map(fn [model, cost, calls] -> %{model: model, cost: decimal(cost), calls: calls} end)
  end

  defp network_operations(network, f) do
    Sql.rows(
      """
      SELECT operation, kind, COALESCE(sum(cost), 0), count(*)
      FROM knowledge.ai_usage_log
      WHERE network_id = $1 AND at >= $2 AND at < $3 AND ($4::text IS NULL OR model = $4)
      GROUP BY operation, kind
      ORDER BY sum(cost) DESC
      """,
      [network, f.from, f.to, f.model]
    )
    |> Enum.map(fn [operation, kind, cost, calls] ->
      %{operation: operation, kind: kind, cost: decimal(cost), calls: calls}
    end)
  end

  defp network_days(network, f) do
    Sql.rows(
      """
      SELECT (at AT TIME ZONE $4)::date, COALESCE(sum(cost), 0), count(*)
      FROM knowledge.ai_usage_log
      WHERE network_id = $1 AND at >= $2 AND at < $3 AND ($5::text IS NULL OR model = $5)
      GROUP BY 1
      ORDER BY 1
      """,
      [network, f.from, f.to, f.timezone, f.model]
    )
    |> Enum.map(fn [date, cost, calls] -> %{date: date, cost: decimal(cost), calls: calls} end)
  end

  defp network_recent(network, f) do
    Sql.rows(
      """
      SELECT at, network_id, actor_id, api_key_id, api_key_name, kind, operation, model,
             prompt_tokens, completion_tokens, cost, latency_ms, status, key_source
      FROM knowledge.ai_usage_log
      WHERE network_id = $1 AND at >= $2 AND at < $3 AND ($4::text IS NULL OR model = $4)
      ORDER BY seq DESC
      LIMIT 20
      """,
      [network, f.from, f.to, f.model]
    )
    |> Enum.map(&recent_row/1)
  end

  defp network_actors(network, f) do
    Sql.rows(
      """
      SELECT actor_id, COALESCE(sum(cost), 0), count(*), COALESCE(sum(prompt_tokens), 0)
      FROM knowledge.ai_usage_log
      WHERE network_id = $1 AND at >= $2 AND at < $3 AND ($4::text IS NULL OR model = $4)
      GROUP BY actor_id
      ORDER BY sum(cost) DESC
      """,
      [network, f.from, f.to, f.model]
    )
    |> Enum.map(fn [actor, cost, calls, tokens] ->
      %{actor_id: actor, cost: decimal(cost), calls: calls, prompt_tokens: tokens}
    end)
  end

  defp network_keys(network, f) do
    Sql.rows(
      """
      SELECT api_key_id, api_key_name,
             CASE WHEN api_key_id IS NOT NULL THEN 'key'
                  WHEN actor_id = 'system' THEN 'system'
                  ELSE 'web' END,
             COALESCE(sum(cost), 0), count(*)
      FROM knowledge.ai_usage_log
      WHERE network_id = $1 AND at >= $2 AND at < $3 AND ($4::text IS NULL OR model = $4)
      GROUP BY api_key_id, api_key_name,
               CASE WHEN api_key_id IS NOT NULL THEN 'key'
                    WHEN actor_id = 'system' THEN 'system'
                    ELSE 'web' END
      ORDER BY sum(cost) DESC
      """,
      [network, f.from, f.to, f.model]
    )
    |> Enum.map(fn [id, name, origin, cost, calls] ->
      %{
        api_key_id: id,
        api_key_name: name,
        origin: String.to_atom(origin),
        cost: decimal(cost),
        calls: calls
      }
    end)
  end

  defp network_budget(network, f) do
    case Sql.rows(
           """
           SELECT b.monthly_limit, b.alert_at, b.updated_at, b.updated_by,
                  COALESCE((SELECT sum(m.cost)
                            FROM knowledge.ai_usage_log m
                            WHERE m.network_id = $1 AND m.at >= $2 AND m.at < $3
                              AND m.key_source = 'instance'), 0)
           FROM knowledge.ai_budgets b
           WHERE b.network_id = $1
           """,
           [network, f.month_from, f.month_to]
         ) do
      [] -> nil
      [row] -> budget(row)
    end
  end

  # ── instance-side aggregates ─────────────────────────────────────────────────────────────

  defp budgets(f) do
    Sql.instance_rows(
      """
      SELECT b.network_id, b.monthly_limit, b.alert_at, b.updated_at, b.updated_by,
             COALESCE((SELECT sum(m.cost)
                       FROM knowledge.ai_usage_log m
                       WHERE m.network_id = b.network_id AND m.at >= $1 AND m.at < $2
                         AND m.key_source = 'instance'), 0)
      FROM knowledge.ai_budgets b
      ORDER BY b.network_id
      """,
      [f.month_from, f.month_to]
    )
    |> Enum.map(fn [network | rest] -> Map.merge(%{network_id: network}, budget(rest)) end)
  end

  defp models(f) do
    Sql.instance_rows(
      """
      SELECT model, COALESCE(sum(cost), 0), count(*)
      FROM knowledge.ai_usage_log
      WHERE at >= $1 AND at < $2 AND ($3::text IS NULL OR model = $3)
      GROUP BY model
      ORDER BY sum(cost) DESC
      """,
      [f.from, f.to, f.model]
    )
    |> Enum.map(fn [model, cost, calls] -> %{model: model, cost: decimal(cost), calls: calls} end)
  end

  defp operations(f) do
    Sql.instance_rows(
      """
      SELECT operation, kind, COALESCE(sum(cost), 0), count(*)
      FROM knowledge.ai_usage_log
      WHERE at >= $1 AND at < $2 AND ($3::text IS NULL OR model = $3)
      GROUP BY operation, kind
      ORDER BY sum(cost) DESC
      """,
      [f.from, f.to, f.model]
    )
    |> Enum.map(fn [operation, kind, cost, calls] ->
      %{operation: operation, kind: kind, cost: decimal(cost), calls: calls}
    end)
  end

  defp days(f) do
    Sql.instance_rows(
      """
      SELECT (at AT TIME ZONE $3)::date, COALESCE(sum(cost), 0), count(*)
      FROM knowledge.ai_usage_log
      WHERE at >= $1 AND at < $2 AND ($4::text IS NULL OR model = $4)
      GROUP BY 1
      ORDER BY 1
      """,
      [f.from, f.to, f.timezone, f.model]
    )
    |> Enum.map(fn [date, cost, calls] -> %{date: date, cost: decimal(cost), calls: calls} end)
  end

  defp recent(f) do
    Sql.instance_rows(
      """
      SELECT at, network_id, actor_id, api_key_id, api_key_name, kind, operation, model,
             prompt_tokens, completion_tokens, cost, latency_ms, status, key_source
      FROM knowledge.ai_usage_log
      WHERE at >= $1 AND at < $2 AND ($3::text IS NULL OR model = $3)
      ORDER BY seq DESC
      LIMIT 20
      """,
      [f.from, f.to, f.model]
    )
    |> Enum.map(&recent_row/1)
  end

  # ── rows to maps ────────────────────────────────────────────────────────────────────────

  defp totals([cost, calls, prompt, completion, errors, missing, own]) do
    %{
      cost: decimal(cost),
      own_key_cost: decimal(own),
      calls: calls,
      prompt_tokens: prompt,
      completion_tokens: completion,
      errors: errors,
      missing_cost: missing
    }
  end

  defp network([network, cost, calls, prompt, completion, errors, missing, own, last_at]) do
    %{
      network_id: network,
      cost: decimal(cost),
      own_key_cost: decimal(own),
      calls: calls,
      prompt_tokens: prompt,
      completion_tokens: completion,
      errors: errors,
      missing_cost: missing,
      last_at: last_at
    }
  end

  defp budget([limit, alert, updated_at, updated_by, spent]) do
    limit = decimal(limit)
    alert = decimal(alert)
    spent = decimal(spent)

    budget = %AiBudget{
      network_id: nil,
      monthly_limit: Decimal.to_float(limit),
      alert_at: Decimal.to_float(alert),
      updated_at: updated_at,
      updated_by: updated_by
    }

    %{
      limit: limit,
      alert_at: alert,
      spent_month: spent,
      share: AiBudget.share(budget, Decimal.to_float(spent)),
      status: AiBudget.status(budget, Decimal.to_float(spent)),
      updated_at: updated_at,
      updated_by: updated_by
    }
  end

  @doc "Creates or replaces a network's budget (instance admin; the instance policy allows it)."
  def save_budget(%AiBudget{} = budget) do
    Sql.instance_run(
      """
      INSERT INTO knowledge.ai_budgets (network_id, monthly_limit, alert_at, updated_at, updated_by)
      VALUES ($1, $2, $3, $4, $5)
      ON CONFLICT (network_id) DO UPDATE
        SET monthly_limit = EXCLUDED.monthly_limit,
            alert_at = EXCLUDED.alert_at,
            updated_at = EXCLUDED.updated_at,
            updated_by = EXCLUDED.updated_by
      """,
      [
        budget.network_id,
        Decimal.from_float(budget.monthly_limit),
        Decimal.from_float(budget.alert_at),
        budget.updated_at,
        budget.updated_by
      ],
      budget.network_id
    )

    :ok
  end

  @doc "Removes a network's budget."
  def clear_budget(network) do
    Sql.instance_run("DELETE FROM knowledge.ai_budgets WHERE network_id = $1", [network])
    :ok
  end

  defp recent_row([
         at,
         network,
         actor,
         key_id,
         key_name,
         kind,
         operation,
         model,
         prompt,
         completion,
         cost,
         latency,
         status,
         key_source
       ]) do
    %{
      at: at,
      network_id: network,
      actor_id: actor,
      api_key_id: key_id,
      api_key_name: key_name,
      kind: kind,
      operation: operation,
      model: model,
      prompt_tokens: prompt,
      completion_tokens: completion,
      cost: decimal(cost),
      latency_ms: latency,
      status: status,
      key_source: key_source
    }
  end

  defp range(f), do: %{from: f.from, to: f.to, timezone: f.timezone}

  defp scope_network(nil), do: nil
  defp scope_network(%Scope{network_id: network}), do: network

  defp decimal(nil), do: Decimal.new(0)
  defp decimal(%Decimal{} = value), do: value
  defp decimal(value) when is_integer(value), do: Decimal.new(value)
  defp decimal(value) when is_float(value), do: Decimal.from_float(value)
end
