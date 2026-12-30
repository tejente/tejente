defmodule TejenteWeb.Test.Bench do
  @moduledoc """
  A large network in a database of its own and the plans of what the product asks of it (PF9, PF10,
  SPRINT-156). `run/1` creates the database, fills it, runs the operations of `TejenteWeb.Test.Operations`
  there, explains every SELECT they send and returns the report (`TejenteWeb.Test.BenchReport`).

  The rows are made by the product (`TejenteWeb.Test.OperationsWorld`, the template network) and multiplied
  in SQL (`bench/seed.sql`). `scripts/bench_queries.sh` runs it in a container with limits and the normal
  suite runs it small, on the server of the tests.

  The database is created by `run/1` and its name must end in `_bench`. The repos of the contexts are used
  through instances of their own (`put_dynamic_repo`), so the ones of the application are not touched.
  """
  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Test.QueryCount
  alias TejenteWeb.Test.{BenchReport, Operations, OperationsWorld}

  @seed Path.join(__DIR__, "bench/seed.sql")
  @external_resource @seed

  @repos [
    Tejente.Networks.Shared.Infrastructure.Repo,
    Tejente.Knowledge.Shared.Infrastructure.Repo,
    Tejente.Accounts.Shared.Infrastructure.Repo
  ]
  @apps [:tejente_networks, :tejente_knowledge, :tejente_accounts]
  @knowledge Tejente.Knowledge.Shared.Infrastructure.Repo

  # `areas`: of the template, the things of each kind it has. `others`: how many small networks are beside the
  # large one, each with a hundredth of it. `seconds`: how long one operation may take before it is left.
  @sizes %{
    tiny: %{
      claims: 2_000,
      events: 3_000,
      handoffs: 300,
      works: 300,
      documents: 40,
      vectors: 200,
      usage: 100,
      areas: 2,
      others: 1,
      seconds: 20
    },
    small: %{
      claims: 2_000,
      events: 5_000,
      handoffs: 500,
      works: 500,
      documents: 100,
      vectors: 300,
      usage: 200,
      areas: 2,
      others: 2,
      seconds: 30
    },
    full: %{
      claims: 100_000,
      events: 500_000,
      handoffs: 20_000,
      works: 20_000,
      documents: 5_000,
      vectors: 10_000,
      usage: 20_000,
      areas: 12,
      others: 5,
      seconds: 60
    }
  }

  def sizes, do: @sizes

  @doc "Raises unless `name` is that of a database the seed may fill: one that ends in `_bench`."
  def check_name!(name) do
    unless is_binary(name) and Regex.match?(~r/\A[a-z0-9_]+_bench\z/, name) do
      raise ArgumentError,
            "refused: the database #{inspect(name)} is not a benchmark database (its name ends in _bench)"
    end

    name
  end

  @doc """
  Creates the database `name` and migrates the three contexts into it. It needs no application started, only
  the configuration of the repos.
  """
  def create!(name) do
    check_name!(name)
    {:ok, _} = Application.ensure_all_started(:ecto_sql)
    {:ok, _} = Application.ensure_all_started(:postgrex)
    admin!("CREATE DATABASE #{name}")

    try do
      migrate!(name)
    rescue
      error ->
        drop!(name)
        reraise error, __STACKTRACE__
    end
  end

  defp migrate!(name) do
    # each context has a schema of its own, so the order between them does not matter
    for {app, repo} <- Enum.zip(@apps, @repos) do
      previous = repo.get_dynamic_repo()
      pid = start_repo!(repo, name)

      try do
        path = Application.app_dir(app, "priv/repo/migrations")
        Ecto.Migrator.run(repo, path, :up, all: true, dynamic_repo: pid, log: false)
      after
        repo.put_dynamic_repo(previous)
        Supervisor.stop(pid)
      end
    end

    :ok
  end

  @doc "Drops the database `name`."
  def drop!(name) do
    check_name!(name)
    admin!("DROP DATABASE IF EXISTS #{name} WITH (FORCE)")
  end

  @doc """
  Measures in the database `:database`: a new one, dropped at the end, or with `created: true` the one
  `create!/1` made, which is left. `:size` is a key of `sizes/0`, `:log` a function of one line of progress.
  Returns the report as a map.
  """
  def run(opts) do
    database = check_name!(Keyword.fetch!(opts, :database))
    size = Map.fetch!(@sizes, Keyword.fetch!(opts, :size))
    log = Keyword.get(opts, :log, fn _ -> :ok end)
    created? = Keyword.get(opts, :created, false)
    unless created?, do: create!(database)

    try do
      with_repos(database, fn -> measure_network(size, log) end)
    after
      unless created?, do: drop!(database)
    end
  end

  defp measure_network(size, log) do
    started = now()
    world = step(log, "template network", fn -> OperationsWorld.build(size.areas) end)
    network = world.session.assigns.network
    step(log, "seed", fn -> seed(network, size) end)
    counts = counts(network)
    operations = step(log, "operations", fn -> measure(world, size, log) end)
    report = step(log, "explain", fn -> BenchReport.build(@knowledge, network, operations) end)

    Map.merge(report, %{
      size: size,
      dimensions: dimensions(),
      network: network,
      rows: counts,
      seconds: div(now() - started, 1000)
    })
  end

  defp step(log, name, fun) do
    log.("#{name}...")
    started = now()
    result = fun.()
    log.("#{name}: #{now() - started} ms")
    result
  end

  defp now, do: System.monotonic_time(:millisecond)

  defp dimensions, do: Application.fetch_env!(:tejente_knowledge, :embedding_dimensions)

  # --- the database -----------------------------------------------------------

  defp start_repo!(repo, database) do
    {:ok, pid} =
      repo.start_link(
        name: nil,
        database: database,
        pool: DBConnection.ConnectionPool,
        pool_size: 2
      )

    repo.put_dynamic_repo(pid)
    pid
  end

  # the repos of the contexts, in this process, on instances connected to `database`
  defp with_repos(database, fun) do
    previous = Map.new(@repos, &{&1, &1.get_dynamic_repo()})
    pids = Enum.map(@repos, &start_repo!(&1, database))

    try do
      fun.()
    after
      for pid <- pids, do: Supervisor.stop(pid)
      for {repo, pid} <- previous, do: repo.put_dynamic_repo(pid)
    end
  end

  # on the database `postgres` of the server the repos are configured for
  defp admin!(sql) do
    opts =
      @knowledge.config()
      |> Keyword.take([:hostname, :port, :username, :password])
      |> Keyword.merge(database: "postgres", pool_size: 1)

    {:ok, conn} = Postgrex.start_link(opts)

    try do
      Postgrex.query!(conn, sql, [], timeout: :infinity)
    after
      GenServer.stop(conn)
    end
  end

  # --- the seed ---------------------------------------------------------------

  defp query!(sql, params \\ []), do: @knowledge.query!(sql, params, timeout: :infinity)

  defp seed(template, size) do
    for statement <- File.read!(@seed) |> String.split(~r/^--;$/m), do: query!(statement)

    # the vector index is built once over all the rows, as a restore does, not row by row
    [[index]] =
      query!("SELECT pg_get_indexdef('knowledge.vector_index_embedding'::regclass)").rows

    query!("DROP INDEX knowledge.vector_index_embedding")

    sizes = Map.put(Map.take(size, seeded()), :dimensions, dimensions())
    small = Map.new(sizes, fn {k, v} -> {k, small(k, v)} end)
    for i <- 1..size.others, do: seed_network(template, "bench-small-#{i}", small)

    # the large network is the template one, which has the areas, the members and the key of who asks
    seed_network(template, template, sizes)
    query!(index)

    # the triggers noted every row as a change to apply to the trays; in a network that has been working the
    # rounds have applied them already
    query!("DELETE FROM knowledge.pending_changes")
    query!("VACUUM (ANALYZE)")
  end

  defp seeded, do: [:claims, :events, :handoffs, :works, :documents, :vectors, :usage]

  defp small(:dimensions, v), do: v
  defp small(_key, v), do: max(div(v, 100), 4)

  defp seed_network(template, network, sizes),
    do: query!("SELECT bench.seed($1, $2, $3)", [template, network, sizes])

  defp counts(network) do
    for table <-
          ~w(claims claim_states events lexical_index lexical_words lexical_words_pending vector_index handoffs work_items documents
             document_fragments claim_fragments usage_log gaps disputes edges entities entity_links
             pointers pointer_links skills skill_versions cases question_cache),
        into: %{} do
      [[large, all]] =
        query!(
          "SELECT count(*) FILTER (WHERE network_id = $1), count(*) FROM knowledge.#{table}",
          [network]
        ).rows

      {table, %{network: large, all: all}}
    end
  end

  # --- the operations ---------------------------------------------------------

  # the reads of the MCP tools and screens, `pending` in its two ways, and what only an adapter asks
  defp operations do
    Enum.filter(
      Operations.all(),
      &(not String.starts_with?(&1.name, "idle") and &1.name != "tray round after a change")
    ) ++ probes()
  end

  defp measure(context, size, log),
    do: Enum.map(operations(), &measure_one(&1, context, size.seconds, log))

  defp measure_one(operation, context, seconds, log) do
    before = prepare(operation, context, seconds)

    {{status, _, ms}, statements} =
      QueryCount.count(
        fn -> bounded(fn -> operation.run.(context) end, seconds) end,
        annotate: &session/1
      )

    status = if before == :ok, do: status, else: {:before, before}
    log.("  #{operation.name}: #{inspect(status)} #{ms} ms, #{length(statements)} statements")
    %{name: operation.name, status: status, ms: ms, statements: statements}
  end

  # what has to happen first is not captured, and may not be possible on a network this large
  defp prepare(%{before: nil}, _context, _seconds), do: :ok

  defp prepare(operation, context, seconds) do
    {status, _, _} = bounded(fn -> operation.before.(context) end, 3 * seconds)
    status
  end

  # in a process of its own, so that one that does not end in time is left and the next one runs
  defp bounded(fun, seconds) do
    dynamic = Map.new(@repos, &{&1, &1.get_dynamic_repo()})
    started = now()

    task =
      Task.async(fn ->
        for {repo, pid} <- dynamic, do: repo.put_dynamic_repo(pid)

        try do
          {:ok, fun.()}
        rescue
          error -> {{:error, String.slice(Exception.message(error), 0, 500)}, nil}
        catch
          kind, reason -> {{:error, String.slice(inspect({kind, reason}), 0, 500)}, nil}
        end
      end)

    case Task.yield(task, seconds * 1000) || Task.shutdown(task, :brutal_kill) do
      {:ok, {status, result}} -> {status, result, now() - started}
      nil -> {:timeout, nil, now() - started}
    end
  end

  # What the session that sent a read had set, asked on the same connection, once for each text, set of filters
  # given, first parameter (the network, in the knowledge tables) and process. A network of this size sends
  # some queries hundreds of thousands of times, so only the first keeps its parameters; the rest keep which
  # of them were null. A query that failed keeps them and says why: its connection may be gone, and it is not
  # asked anything.
  defp session(%{repo: repo, query: sql} = meta) do
    params = meta[:params] || []
    key = {__MODULE__, repo, sql, Enum.map(params, &is_nil/1), List.first(params)}

    cond do
      not Regex.match?(~r/\A\s*(SELECT|WITH)\b.*\bFROM\b/is, sql) ->
        %{params: []}

      match?({:error, _}, meta[:result]) ->
        {:error, error} = meta.result

        Map.merge(Process.get(key, %{}), %{failed: String.slice(Exception.message(error), 0, 300)})

      known = Process.get(key) ->
        Map.put(known, :params, Enum.map(params, &if(is_nil(&1), do: nil, else: true)))

      true ->
        [[role, network, instance, scan]] =
          repo.query!(
            """
            SELECT current_user::text, current_setting('app.network_id', true),
                   current_setting('app.instance', true), current_setting('hnsw.iterative_scan', true)
            """,
            [],
            log: false,
            telemetry_event: nil
          ).rows

        session = %{session: %{role: role, network: network, instance: instance, scan: scan}}
        Process.put(key, session)
        session
    end
  end

  # Queries of the adapters that no read operation sends and that SPRINT-157 looks at: run as the product
  # runs them, with values that find a few rows.
  defp probes do
    alias Tejente.Knowledge.Claims.Infrastructure.EctoClaimStore, as: Claims
    alias Tejente.Knowledge.Documents.Infrastructure.EctoDocumentStore, as: Documents
    alias Tejente.Knowledge.Documents.Infrastructure.EctoFragmentStore, as: Fragments
    alias Tejente.Knowledge.Handoffs.Infrastructure.EctoHandoffStore, as: Handoffs
    alias Tejente.Knowledge.Shared.Infrastructure.EctoEventStore, as: Events
    alias Tejente.Knowledge.Shared.Infrastructure.EctoUsageLog, as: Usage
    alias Tejente.Knowledge.Work.Infrastructure.EctoWorkStore, as: Works

    since = ~U[2026-11-25 00:00:00Z]

    [
      {"events head", &Events.head/1},
      {"events read_after the last 50", &Events.read_after(&1, Events.head(&1) - 50, 100)},
      {"events recent by type",
       &Events.recent(&1, %{types: ["ClaimPublished"], from: since}, 20)},
      {"events of one stream", &Enum.to_list(Events.read(&1, %{stream: "claim:claim_bench_11"}))},
      {"handoffs of one side", &Handoffs.list(&1, %{sides: ["p7"]})},
      {"handoffs one member wrote", &Handoffs.list(&1, %{writer: "p7"})},
      {"handoffs that ended", &Handoffs.list(&1, %{ended_by: ~U[2020-01-01 00:00:00Z]})},
      {"works open for claims",
       &Works.list(&1, %{claims: Enum.map(1..10, fn i -> "claim_bench_#{i}" end), states: [:open]})},
      {"documents by vault_ref", &Documents.list(&1, %{vault_ref: "vault_" <> md5("d7")})},
      {"documents by content", &Documents.list(&1, %{sha256: "sha256:" <> md5("d7")})},
      {"documents whose custody ended",
       &Documents.list(&1, %{retained_until: ~U[2020-01-01 00:00:00Z]})},
      {"claims by vault_ref", &Claims.list(&1, %{vault_ref: "vault_" <> md5("d7")})},
      {"claim rows", &Claims.list_rows(&1, %{states: [:active]})},
      {"claim rows with their words", &Claims.list_rows(&1, %{states: [:active], words?: true})},
      {"proposals of one import",
       &Claims.list(&1, %{states: [:proposed], import: "import_bench_7"})},
      {"fragments of 10 vectors",
       fn scope ->
         ids = for f <- Fragments.list_document(scope, "document_bench_7"), do: f.vector_id
         Fragments.by_vector_ids(scope, ids)
       end},
      {"usage of one claim", &Usage.list(&1, %{claim: "claim_bench_11"})},
      {"usage of one area", &Usage.list(&1, %{area: "area-1", from: since})}
    ]
    |> Enum.map(fn {name, probe} -> probe_row(name, probe, &Operations.network/1) end)
    |> Kernel.++(small_probes())
  end

  # The same events asked by a small network, written before the large one: an index that does not lead with
  # the network has all the rows of the others to go through.
  defp small_probes do
    alias Tejente.Knowledge.Shared.Infrastructure.EctoEventStore, as: Events

    for {name, probe} <- [
          {"events head, small network", &Events.head/1},
          {"events recent by type, small network",
           &Events.recent(&1, %{types: ["ClaimPublished"]}, 20)}
        ] do
      probe_row(name, probe, fn _ -> "bench-small-1" end)
    end
  end

  defp probe_row(name, probe, network) do
    %{
      name: "probe: " <> name,
      before: nil,
      run: fn context -> probe.(Scope.new(network.(context))) end
    }
  end

  defp md5(value), do: :md5 |> :crypto.hash(value) |> Base.encode16(case: :lower)
end
