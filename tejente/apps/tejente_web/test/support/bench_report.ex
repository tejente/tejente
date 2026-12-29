defmodule TejenteWeb.Test.BenchReport do
  @moduledoc """
  The plans of the queries the operations sent (PF10): each distinct SELECT once, with the role and network
  setting it ran with and its own parameters, in a read-only transaction that is rolled back. What locks rows
  or has effects is explained without being run. A plan taken as the owner is never the one of the product.
  """
  @large_table 1_000
  @statement_timeout "60000"

  # (operator, left, right) of the conditions of the product's queries, with the text that shows it is in use
  @operators [
    {"=", "text", "text", ~r/[^<>!]=\s/},
    {">", "bigint", "bigint", ~r/seq > /},
    {"=", "integer", "integer", ~r/version = /},
    {"<", "timestamp with time zone", "timestamp with time zone",
     ~r/(valid_until|recorded_at|at) < /},
    {"<=", "timestamp with time zone", "timestamp with time zone", ~r/<= /},
    {">=", "timestamp with time zone", "timestamp with time zone", ~r/>= /},
    {"@>", "jsonb", "jsonb", ~r/@>/},
    {"@>", "anyarray", "anyarray", ~r/@>/},
    {"&&", "anyarray", "anyarray", ~r/&&/},
    {"@@", "tsvector", "tsquery", ~r/@@/},
    {"->>", "jsonb", "text", ~r/->>/},
    {"->", "jsonb", "text", ~r/->[^>]/},
    {"?", "jsonb", "text", ~r/ \? /},
    {"#>", "jsonb", "text[]", ~r/#>/},
    {"<=>", "vector", "vector", ~r/<=>/},
    {"~~", "text", "text", ~r/\bLIKE\b/i}
  ]

  @doc "The report of `operations`, as `TejenteWeb.Test.Bench` measured them, explained through `repo`."
  def build(repo, network, operations) do
    sizes = table_sizes(repo)

    queries =
      operations
      |> distinct()
      |> lend_sessions()
      |> Enum.map(&explain(repo, &1, sizes))
      |> Enum.sort_by(&{-(&1.ms || 0.0), -(&1.buffers || 0), &1.sql})
      |> Enum.with_index(1)
      |> Enum.map(fn {query, n} -> Map.put(query, :n, n) end)

    experiments = experiments(repo, network, queries, sizes)
    queries = Enum.map(queries, &Map.drop(&1, [:text, :raw_params]))

    %{
      postgres: value(repo, "SELECT version()"),
      settings: settings(repo),
      operations: Enum.map(operations, &summary/1),
      queries: queries,
      leakproof: leakproof(repo, queries),
      indexes_under_rls: experiments
    }
  end

  defp value(repo, sql), do: repo.query!(sql).rows |> hd() |> hd()

  defp settings(repo) do
    for name <- ~w(shared_buffers maintenance_work_mem max_connections max_parallel_workers
                   max_parallel_workers_per_gather),
        into: %{},
        do: {name, value(repo, "SHOW #{name}")}
  end

  defp table_sizes(repo) do
    repo.query!("""
    SELECT c.relname, c.reltuples FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname IN ('knowledge', 'networks', 'accounts') AND c.relkind = 'r'
    """).rows
    |> Map.new(fn [name, rows] -> {name, rows} end)
  end

  defp summary(operation) do
    %{
      name: operation.name,
      status: inspect(operation.status),
      ms: operation.ms,
      statements: length(operation.statements),
      reads: Enum.count(operation.statements, &read?(&1.sql)),
      failed: Enum.find_value(operation.statements, & &1[:failed])
    }
  end

  defp read?(sql), do: Regex.match?(~r/\A\s*(SELECT|WITH)\b.*\bFROM\b/is, sql)

  @doc "The compact summary of a report: what one reads; the plans are in its JSON."
  def text(report) do
    [
      header(report),
      operations_table(report.operations),
      queries_table(report.queries, 40),
      failed_queries(report.queries, 40),
      full_scans(report.queries),
      experiments_text(report.indexes_under_rls),
      leakproof_text(report.leakproof)
    ]
    |> Enum.join("\n")
  end

  defp header(report) do
    rows =
      report.rows
      |> Enum.sort()
      |> Enum.map_join(", ", fn {table, n} -> "#{table} #{n.network}/#{n.all}" end)

    """
    Plans of the queries at volume (size: large network / all networks)
    #{report.postgres}
    settings: #{Enum.map_join(report.settings, ", ", fn {k, v} -> "#{k}=#{v}" end)}
    vector dimensions: #{report.dimensions}; measured in #{report.seconds} s
    rows: #{rows}
    """
  end

  defp operations_table(operations) do
    "## Operations (wall time is that of this machine, only a guide)\n\n" <>
      table(
        ["operation", "status", "ms", "reads", "statements"],
        Enum.map(operations, &[&1.name, status(&1), &1.ms, &1.reads, &1.statements])
      )
  end

  # why it could not be run: the query that failed says more than the answer of the tool
  defp status(%{status: ":ok"}), do: "ok"
  defp status(%{failed: nil, status: status}), do: String.slice(status, 0, 120)

  defp status(%{failed: failed}),
    do: "query failed: " <> (failed |> String.split() |> Enum.join(" "))

  defp queries_table(queries, top) do
    "## Queries, slowest first (#{length(queries)} distinct; the first #{top})\n\n" <>
      (queries |> Enum.take(top) |> Enum.map_join("\n", &query_text/1))
  end

  defp failed_queries(queries, shown) do
    case Enum.filter(queries, &(&1.failed && &1.n > shown)) do
      [] ->
        ""

      failed ->
        "## Queries that failed in their operation\n\n" <>
          Enum.map_join(failed, "\n", &query_text/1)
    end
  end

  defp query_text(q) do
    measure =
      cond do
        q.error ->
          "ERROR " <> String.slice(q.error, 0, 200)

        q.ran_out ->
          "planned only, running it did not end: " <> String.slice(q.ran_out, 0, 120)

        not q.analyzed ->
          "explained without running (locks or effects)"

        true ->
          "#{ms(q.ms)} ms, #{q.buffers} buffers, rows read #{q.rows_read} / returned #{q.rows_returned}"
      end

    calls =
      q.calls
      |> Enum.sort_by(&(-elem(&1, 1)))
      |> Enum.map_join(", ", fn {o, n} -> "#{o} x#{n}" end)

    lent =
      if q.session_lent,
        do: " (explained with the session of another query: its own was gone)",
        else: ""

    failed = if q.failed, do: "\n  FAILED IN THE OPERATION: #{q.failed}#{lent}", else: ""

    """
    ##{q.n} [#{q.role} #{q.network}] #{measure}#{failed}
      index: #{list(q.indexes)}; full scans of large tables: #{list(q.full_scans)}
      plan: #{q.line}
      sql: #{String.slice(q.sql, 0, 300)}
      by: #{String.slice(calls, 0, 200)}
    """
  end

  defp ms(nil), do: "-"
  defp ms(value), do: :erlang.float_to_binary(value / 1, decimals: 2)

  defp list([]), do: "none"
  defp list(values), do: Enum.join(values, ", ")

  defp full_scans(queries) do
    rows =
      for q <- queries, q.full_scans != [] do
        ["##{q.n}", list(q.full_scans), ms(q.ms), q.rows_read, q.rows_returned]
      end

    "## Queries that read a whole large table\n\n" <>
      table(["query", "table", "ms", "rows read", "returned"], rows)
  end

  defp experiments_text(experiments) do
    "## What row level security lets an index do (owner = contrast only)\n\n" <>
      Enum.map_join(experiments, "\n", &experiment_text/1)
  end

  defp experiment_text(%{error: error, name: name}), do: "#{name}: #{error}\n"

  defp experiment_text(experiment) do
    "#{experiment.name}\n  sql: #{String.slice(experiment.sql, 0, 300)}\n" <>
      plans_text("tejente_app (product)", experiment.product) <>
      plans_text("owner (contrast)", experiment.owner_contrast)
  end

  defp plans_text(who, plans) do
    "  #{who}, as planned: #{plan_text(plans.chosen)}\n" <>
      "  #{who}, only the GIN, seqscan off: #{plan_text(plans.forced)}\n"
  end

  defp plan_text(%{error: error}), do: error

  defp plan_text(plan),
    do:
      "index #{list(plan.indexes)}, #{ms(plan.ms)} ms, #{plan.buffers} buffers\n      #{plan.line}"

  defp leakproof_text(rows) do
    "## Operators in use and whether their function is leakproof (pg_proc)\n\n" <>
      table(
        ["operator", "function", "leakproof", "distinct queries"],
        Enum.map(rows, &[&1.operator, &1.function, &1.leakproof, &1.queries])
      )
  end

  defp table(header, rows) do
    line = fn cells -> "| " <> Enum.map_join(cells, " | ", &to_string/1) <> " |\n" end
    line.(header) <> line.(Enum.map(header, fn _ -> "---" end)) <> Enum.map_join(rows, "", line)
  end

  @doc "Whether `sql` may be run by `EXPLAIN ANALYZE`: it reads, takes no lock and has no effect."
  def analyzable?(sql) do
    read?(sql) and
      not Regex.match?(
        ~r/\bFOR\s+(NO\s+KEY\s+)?(UPDATE|SHARE|KEY\s+SHARE)\b|\b(INSERT\s+INTO|DELETE\s+FROM)\b|\bUPDATE\s+[\w."]+\s+SET\b|\b(nextval|setval|set_config|pg_notify|pg_advisory\w*|pg_sleep)\s*\(/i,
        sql
      )
  end

  # One for each text, role, network and set of optional filters given (which parameters are null changes the plan),
  # with the parameters of the first time and who sent it how often.
  defp distinct(operations) do
    operations
    |> Enum.flat_map(fn operation ->
      for s <- operation.statements, read?(s.sql), do: {operation.name, s}
    end)
    |> Enum.group_by(fn {_, s} ->
      {s.repo, squish(s.sql), s[:session][:role], s[:session][:network],
       Enum.map(s.params, &is_nil/1)}
    end)
    |> Enum.map(fn {{repo, sql, _role, _network, _given}, [{_, earliest} | _] = sent} ->
      # the call that failed, if any, is the one to explain
      failed = Enum.find_value(sent, fn {_, s} -> s[:failed] && s end)
      first = failed || earliest

      %{
        failed: failed && failed.failed,
        lent: false,
        repo: repo,
        sql: sql,
        text: first.sql,
        params: first.params,
        # a query whose session was never read (its process was left in the middle) is not explained
        session: Enum.find_value(sent, fn {_, s} -> s[:session] end),
        calls: Enum.frequencies_by(sent, &elem(&1, 0))
      }
    end)
  end

  # A query that failed and was never answered before has no session that could be read: its connection was
  # gone. It is explained with that of another query of the same repo, and the report says so.
  defp lend_sessions(queries) do
    Enum.map(queries, fn
      %{session: nil, failed: failed} = query when is_binary(failed) ->
        vector? = String.contains?(query.sql, "<=>")

        lender =
          Enum.find(queries, fn other ->
            other.session && other.repo == query.repo &&
              other.session.network == List.first(query.params) &&
              (not vector? or other.session.scan != nil)
          end)

        %{query | session: lender && lender.session, lent: lender != nil}

      query ->
        query
    end)
  end

  defp squish(sql), do: sql |> String.split() |> Enum.join(" ")

  defp explain(repo, query, sizes) do
    base = %{
      sql: query.sql,
      failed: query.failed,
      session_lent: query.lent,
      text: query.text,
      raw_params: query.params,
      params: inspect(query.params, limit: 8, printable_limit: 80),
      calls: query.calls,
      role: query.session && query.session.role,
      network: query.session && query.session.network,
      analyzed: analyzable?(query.text),
      ms: nil,
      buffers: nil,
      rows_read: nil,
      rows_returned: nil,
      indexes: [],
      full_scans: [],
      line: nil,
      plan: nil,
      ran_out: nil,
      error: nil
    }

    if query.session,
      do: explained(repo, query, base, sizes),
      else: %{base | error: "the session was not captured", analyzed: false}
  end

  # one that does not end within the statement timeout keeps the plan it would have, without the figures
  defp explained(repo, query, base, sizes) do
    case plan(repo, query, analyze?: base.analyzed) do
      {:ok, plan, seen} ->
        Map.merge(%{base | role: seen.role, network: seen.network}, metrics(plan, sizes))

      {:error, message} ->
        case base.analyzed && plan(repo, query, analyze?: false) do
          {:ok, plan, seen} ->
            base = %{base | role: seen.role, network: seen.network, analyzed: false}
            Map.merge(base, Map.put(metrics(plan, sizes), :ran_out, message))

          _ ->
            %{base | error: message}
        end
    end
  end

  # EXPLAIN in a transaction with the settings of `query.session`, always rolled back. It is read-only unless
  # something has to be made first (`before:`, the index of an experiment).
  defp plan(repo, query, opts) do
    before = Keyword.get(opts, :before, [])

    options =
      if Keyword.get(opts, :analyze?, true),
        do: "ANALYZE, BUFFERS, FORMAT JSON",
        else: "FORMAT JSON"

    {:error, outcome} =
      repo.transaction(
        fn ->
          for sql <- before, do: repo.query!(sql, [], timeout: :infinity)
          if before == [], do: repo.query!("SET TRANSACTION READ ONLY")
          enter(repo, query.session)

          [[role, network]] =
            repo.query!("SELECT current_user::text, current_setting('app.network_id', true)").rows

          case repo.query("EXPLAIN (#{options}) #{query.text}", query.params, timeout: :infinity) do
            {:ok, %{rows: [[[plan]]]}} ->
              repo.rollback({:ok, plan, %{role: role, network: network}})

            {:error, error} ->
              repo.rollback({:error, Exception.message(error)})
          end
        end,
        timeout: :infinity
      )

    outcome
  end

  defp enter(repo, session) do
    set = fn name, value -> repo.query!("SELECT set_config($1, $2, true)", [name, value]) end
    set.("statement_timeout", @statement_timeout)
    if session.scan, do: set.("hnsw.iterative_scan", session.scan)
    set.("app.network_id", session.network || "")
    set.("app.instance", session.instance || "")
    if session.role == "tejente_app", do: set.("role", session.role)
  end

  @doc false
  def metrics(%{"Plan" => root} = plan, sizes) do
    nodes = nodes(root)
    # without ANALYZE there are no actual numbers
    ran? = Map.has_key?(root, "Actual Rows")

    %{
      ms: plan["Execution Time"],
      buffers: if(ran?, do: (root["Shared Hit Blocks"] || 0) + (root["Shared Read Blocks"] || 0)),
      rows_read:
        if(ran?, do: nodes |> Enum.filter(& &1["Relation Name"]) |> Enum.sum_by(&read/1)),
      rows_returned: if(ran?, do: round(root["Actual Rows"] * root["Actual Loops"])),
      indexes: nodes |> Enum.flat_map(&List.wrap(&1["Index Name"])) |> Enum.uniq(),
      full_scans:
        for(
          %{"Node Type" => "Seq Scan", "Relation Name" => name} <- nodes,
          Map.get(sizes, name, 0) >= @large_table,
          uniq: true,
          do: name
        ),
      line: line(root),
      plan: plan
    }
  end

  defp nodes(node), do: [node | Enum.flat_map(node["Plans"] || [], &nodes/1)]

  defp read(node) do
    per_loop =
      (node["Actual Rows"] || 0) + (node["Rows Removed by Filter"] || 0) +
        (node["Rows Removed by Index Recheck"] || 0)

    round(per_loop * (node["Actual Loops"] || 0))
  end

  # the plan in one line: the nodes, with what each scan uses
  defp line(node) do
    name =
      [
        node["Node Type"],
        node["Index Name"],
        node["Relation Name"] && "on " <> node["Relation Name"]
      ]
      |> Enum.filter(& &1)
      |> Enum.join(" ")

    case node["Plans"] do
      nil -> name
      [one] -> name <> " > " <> line(one)
      many -> name <> " > [" <> Enum.map_join(many, " | ", &line/1) <> "]"
    end
  end

  # --- what row level security lets an index do --------------------------------

  defp leakproof(repo, queries) do
    for {name, left, right, used} <- @operators,
        in_use = Enum.count(queries, &Regex.match?(used, &1.sql)),
        in_use > 0,
        [function, leakproof] <-
          repo.query!(
            """
            SELECT p.proname::text, p.proleakproof FROM pg_operator o
            JOIN pg_proc p ON p.oid = o.oprcode
            WHERE o.oprname = $1 AND format_type(o.oprleft, NULL) = $2 AND format_type(o.oprright, NULL) = $3
            """,
            [name, left, right]
          ).rows do
      %{
        operator: "#{left} #{name} #{right}",
        function: function,
        leakproof: leakproof,
        queries: in_use
      }
    end
  end

  # The GIN of the words and a GIN that `jsonb @>` could use, asked as the product asks and as the owner, who
  # has no policy: as planned, and with the GIN as the only index and the sequential scan off, so that it shows
  # whether it can be used at all. The owner's plan is only the contrast. What is made or dropped for it is
  # rolled back.
  defp experiments(repo, network, queries, sizes) do
    # the search of one question: `search_each` takes a list of them where this one takes a text
    lexical =
      Enum.find(queries, &(&1.sql =~ "l.tsv @@" and is_binary(Enum.at(&1.raw_params, 1))))

    # the one asked for some claims: with no claims there is no `@>` to see
    works =
      Enum.find(queries, fn q ->
        q.sql =~ "work_items" and q.sql =~ "data @> ANY" and is_list(Enum.at(q.raw_params, 3))
      end)

    # the same query for one word that few texts have, where the planner of the owner takes the GIN by itself
    rare = lexical && %{lexical | raw_params: List.replace_at(lexical.raw_params, 1, "term1717")}

    [
      {"lexical_index words", lexical, [], "lexical_index"},
      {"lexical_index, one rare word", rare, [], "lexical_index"},
      {"work_items data @> with a GIN index made for this", works,
       [
         "CREATE INDEX bench_work_items_data ON knowledge.work_items USING gin (data jsonb_path_ops)",
         "ANALYZE knowledge.work_items"
       ], "work_items"}
    ]
    |> Enum.map(fn {name, query, index, table} ->
      if query,
        do: experiment(repo, network, name, query, index, only_gin(repo, table), sizes),
        else: %{name: name, error: "no operation sent this query"}
    end)
  end

  # what leaves the GIN as the only index of `table`: dropped in the transaction that is rolled back
  defp only_gin(repo, table) do
    repo.query!(
      """
      SELECT c.relname::text, k.conname::text FROM pg_index i
      JOIN pg_class c ON c.oid = i.indexrelid
      JOIN pg_am a ON a.oid = c.relam
      LEFT JOIN pg_constraint k ON k.conindid = i.indexrelid AND k.contype IN ('p', 'u')
      WHERE i.indrelid = ('knowledge.' || $1)::regclass AND a.amname <> 'gin'
      ORDER BY 1
      """,
      [table]
    ).rows
    |> Enum.map(fn
      [index, nil] -> "DROP INDEX knowledge.#{index}"
      [_, constraint] -> "ALTER TABLE knowledge.#{table} DROP CONSTRAINT #{constraint} CASCADE"
    end)
  end

  defp experiment(repo, network, name, query, index, only_gin, sizes) do
    forced = only_gin ++ ["SET LOCAL enable_seqscan = off"]

    as = fn role ->
      session = %{role: role, network: network, instance: nil, scan: nil}
      sent = %{text: query.text, params: query.raw_params, session: session}

      %{
        chosen: variant(repo, sent, index, sizes),
        forced: variant(repo, sent, index ++ forced, sizes)
      }
    end

    %{name: name, sql: query.sql, product: as.("tejente_app"), owner_contrast: as.(nil)}
  end

  defp variant(repo, sent, before, sizes) do
    case plan(repo, sent, before: before) do
      {:ok, plan, seen} ->
        plan
        |> metrics(sizes)
        |> Map.take([:indexes, :ms, :buffers, :line, :plan])
        |> Map.put(:role, seen.role)

      {:error, message} ->
        %{error: message}
    end
  end
end
