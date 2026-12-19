defmodule Tejente.EventBus.MigrationCheck do
  @moduledoc """
  Checks that keep the database compatible between two consecutive versions of the
  application (zero-downtime deploys: version N and N+1 share the database).

  One "context" is `%{app: atom, repo: module, prefix: String.t | nil, dir: path}`
  (built from the configured outboxes by `contexts/1`). Every check returns a list
  of issues `%{check: atom, path: String.t | nil, line: pos_integer | nil, message: String.t}`.

    * `lint/1`      — dangerous operations (excellent_migrations); destructive ones are
                      accepted only in files marked `# contract: <why>`.
    * `lock/2`      — applied migrations are immutable (`<dir>/../migrations.lock`, sha256).
    * `shape/1`     — the schema is created first, the outbox exists, every table/index
                      has the context `prefix:`.
    * `drift/1`     — each Ecto schema of the context matches `information_schema`.
    * `events/1`    — every domain event has a frozen JSON fixture that `from_map/1` decodes.

  Run them with `mix ddd.check_migrations` (see `references/11-migrations.md` of the
  elixir-hexagonal-ddd skill).
  """

  @destructive [
    :column_removed,
    :column_renamed,
    :column_type_changed,
    :table_dropped,
    :table_renamed
  ]

  @hints %{
    index_not_concurrently:
      "use create index(..., concurrently: true) with @disable_ddl_transaction true and @disable_migration_lock true (or excellent_migrations:safety-assured-for-next-line on a table created in the same migration)",
    raw_sql_executed:
      "prefer Ecto DSL; if needed, justify it with # excellent_migrations:safety-assured-for-next-line raw_sql_executed",
    column_added_with_default:
      "add the column nullable, then set the default in a second migration",
    not_null_added:
      "expand/contract: add nullable, backfill, CHECK (col IS NOT NULL) NOT VALID, VALIDATE, then NOT NULL in the next release",
    column_reference_added:
      "add the reference with validate: false and validate it in a later migration",
    check_constraint_added:
      "create it NOT VALID (validate: false) and validate it in a later migration",
    column_removed:
      "contract step: stop using the column in release N, remove it in N+1 and mark the file # contract: <why>",
    column_renamed:
      "expand/contract: add the new column, write both, backfill, read the new one, drop the old one later (# contract:)",
    column_type_changed:
      "expand/contract as for a rename (new column + backfill), never in place",
    table_renamed:
      "expand/contract: new table + dual writes + backfill; drop the old one later (# contract:)",
    table_dropped:
      "contract step only after no running version uses it; mark the file # contract: <why>",
    operation_insert: "data migrations go in their own migration, idempotent and batched",
    operation_update: "data migrations go in their own migration, idempotent and batched",
    operation_delete: "data migrations go in their own migration, idempotent and batched",
    json_column_added: "use :map (jsonb), not :json",
    column_volatile_default: "add without default, backfill in batches, then set the default",
    many_columns_index: "keep non-unique indexes to three columns or less"
  }

  # ------------------------------------------------------------------ contexts

  @doc "Contexts of the configured outboxes (`config :tejente_event_bus, outboxes: [...]`)."
  def contexts(root \\ File.cwd!()) do
    for outbox <- Application.get_env(:tejente_event_bus, :outboxes, []) do
      config = outbox.config()

      %{
        app: config.otp_app,
        repo: config.repo,
        prefix: config.prefix,
        dir: Path.join([root, "apps", to_string(config.otp_app), "priv/repo/migrations"])
      }
    end
  end

  def migrations(%{dir: dir}), do: dir |> Path.join("*.exs") |> Path.wildcard() |> Enum.sort()

  # ---------------------------------------------------------------------- lint

  @doc "Dangerous operations in `paths`, minus destructive ones in `# contract:` files."
  def lint(paths) do
    runner = Module.concat(ExcellentMigrations, Runner)

    if Code.ensure_loaded?(runner) do
      case runner.check_migrations(migrations_paths: paths) do
        :safe -> []
        {:dangerous, dangers} -> dangers |> Enum.reject(&contracted?/1) |> Enum.map(&lint_issue/1)
      end
    else
      [
        issue(
          :lint,
          nil,
          nil,
          "excellent_migrations is not available (add it as a :dev/:test dependency)"
        )
      ]
    end
  end

  defp contracted?(%{type: type, path: path}), do: type in @destructive and contract?(path)

  defp lint_issue(%{type: type, path: path, line: line}),
    do:
      issue(
        :lint,
        path,
        line,
        "#{type}: #{Map.get(@hints, type, "see excellent_migrations docs")}"
      )

  defp contract?(path), do: File.read!(path) =~ ~r/^\s*#\s*contract:\s*\S/m

  # ---------------------------------------------------------------------- lock

  @doc """
  Applied migrations are immutable. With `write: true` new migrations are appended to
  the lock instead of being reported; changed or deleted ones are always reported.
  """
  def lock(%{dir: dir} = ctx, opts \\ []) do
    lock_path = lock_path(ctx)
    locked = read_lock(lock_path)
    files = migrations(ctx)
    current = Map.new(files, &{Path.basename(&1), sha(&1)})
    latest = locked |> Map.keys() |> Enum.map(&version/1) |> Enum.max(fn -> "0" end)

    tampered =
      for {name, hash} <- locked, Map.get(current, name) != hash do
        what = if Map.has_key?(current, name), do: "changed", else: "deleted"

        issue(
          :lock,
          Path.join(dir, name),
          nil,
          "applied migration #{what}: never edit or delete a migration that may have run; add a new one"
        )
      end

    new = for {name, _} <- current, not Map.has_key?(locked, name), do: name

    older =
      for name <- new, version(name) <= latest do
        issue(
          :lock,
          Path.join(dir, name),
          nil,
          "version #{version(name)} is older than the latest locked migration #{latest}: regenerate it with a newer timestamp"
        )
      end

    unlocked =
      if opts[:write] do
        if new != [], do: write_lock(lock_path, Map.merge(locked, Map.take(current, new)))
        []
      else
        for name <- new,
            do:
              issue(
                :lock,
                Path.join(dir, name),
                nil,
                "not in #{Path.basename(lock_path)}: review it, then run mix ddd.check_migrations --lock"
              )
      end

    tampered ++ older ++ unlocked
  end

  def lock_path(%{dir: dir}), do: Path.join(Path.dirname(dir), "migrations.lock")

  defp read_lock(path) do
    if File.exists?(path) do
      for line <- File.read!(path) |> String.split("\n", trim: true),
          not String.starts_with?(line, "#"),
          [hash, name] = String.split(line, " ", parts: 2),
          into: %{},
          do: {name, hash}
    else
      %{}
    end
  end

  defp write_lock(path, entries) do
    body =
      entries
      |> Enum.sort_by(fn {name, _} -> name end)
      |> Enum.map_join("\n", fn {name, hash} -> "#{hash} #{name}" end)

    File.write!(
      path,
      "# sha256 of applied migrations: never edit a listed file (mix ddd.check_migrations)\n" <>
        body <> "\n"
    )
  end

  defp sha(path), do: :crypto.hash(:sha256, File.read!(path)) |> Base.encode16(case: :lower)
  defp version(name), do: name |> Path.basename() |> String.split("_", parts: 2) |> hd()

  # --------------------------------------------------------------------- shape

  @doc "Schema created first, outbox present, every table/index with the context prefix."
  def shape(%{prefix: nil}), do: []

  def shape(%{prefix: prefix} = ctx) do
    files = migrations(ctx)
    sources = Map.new(files, &{&1, File.read!(&1)})

    first =
      case files do
        [first | _] ->
          if sources[first] =~ ~r/CREATE SCHEMA IF NOT EXISTS\s+"?#{prefix}"?/i,
            do: [],
            else: [
              issue(
                :shape,
                first,
                nil,
                "the first migration must CREATE SCHEMA IF NOT EXISTS #{prefix}"
              )
            ]

        [] ->
          []
      end

    outbox =
      if files == [] or
           Enum.any?(sources, fn {_, s} ->
             s =~ ~r/Tejente\.EventBus\.Migration\.change\(prefix: "#{prefix}"\)/
           end),
         do: [],
         else: [
           issue(
             :shape,
             ctx.dir,
             nil,
             "no migration calls Tejente.EventBus.Migration.change(prefix: \"#{prefix}\")"
           )
         ]

    prefixes =
      for {path, source} <- sources, line <- unprefixed(source) do
        issue(
          :shape,
          path,
          line,
          "missing prefix: \"#{prefix}\" (every table and index lives in the context schema)"
        )
      end

    first ++ outbox ++ prefixes
  end

  # lines of table/2, index/3 and unique_index/3 calls without a `prefix:` option
  defp unprefixed(source) do
    {_, lines} =
      source
      |> Code.string_to_quoted!()
      |> Macro.prewalk([], fn
        {fun, meta, args} = node, acc
        when fun in [:table, :index, :unique_index] and is_list(args) ->
          opts = List.last(args)
          prefixed? = Keyword.keyword?(opts) and opts != [] and Keyword.has_key?(opts, :prefix)
          {node, if(prefixed?, do: acc, else: [meta[:line] | acc])}

        node, acc ->
          {node, acc}
      end)

    Enum.reverse(lines)
  end

  # --------------------------------------------------------------------- drift

  @doc """
  Compares every Ecto schema module of the context app with the database
  (the repo must be started and migrated).
  """
  def drift(%{app: app, repo: repo, prefix: prefix}, schemas \\ nil) do
    schemas = schemas || schemas_of(app)

    Enum.flat_map(schemas, &drift_schema(&1, repo, prefix))
  end

  defp drift_schema(schema, repo, prefix) do
    table_prefix = schema.__schema__(:prefix) || prefix || "public"
    table = schema.__schema__(:source)
    columns = columns(repo, table_prefix, table)
    where = "#{inspect(schema)} (#{table_prefix}.#{table})"

    if columns == %{} do
      [issue(:drift, nil, nil, "#{where}: table does not exist")]
    else
      fields = schema.__schema__(:fields)

      Enum.flat_map(fields, &field_drift(schema, &1, columns, where)) ++
        unwritable(schema, fields, columns, where)
    end
  end

  defp field_drift(schema, field, columns, where) do
    type = schema.__schema__(:type, field)

    case columns[to_string(schema.__schema__(:field_source, field))] do
      nil ->
        [
          issue(
            :drift,
            nil,
            nil,
            "#{where}: field #{field} has no column (was it removed/renamed before the code stopped using it?)"
          )
        ]

      %{udt: udt} ->
        if compatible?(type, udt),
          do: [],
          else: [
            issue(
              :drift,
              nil,
              nil,
              "#{where}: field #{field} is #{inspect(type)} but the column is #{udt}"
            )
          ]
    end
  end

  # NOT NULL columns without default that the schema never writes: inserts fail
  defp unwritable(schema, fields, columns, where) do
    sources = MapSet.new(fields, &to_string(schema.__schema__(:field_source, &1)))

    for {column, %{nullable: false, default: nil}} <- columns,
        not MapSet.member?(sources, column) do
      issue(
        :drift,
        nil,
        nil,
        "#{where}: column #{column} is NOT NULL without default and not in the schema: inserts will fail"
      )
    end
  end

  defp schemas_of(app) do
    {:ok, modules} = :application.get_key(app, :modules)

    Enum.filter(modules, fn mod ->
      Code.ensure_loaded?(mod) and function_exported?(mod, :__schema__, 1) and
        mod.__schema__(:source) != nil
    end)
  end

  defp columns(repo, schema, table) do
    %{rows: rows} =
      repo.query!(
        """
        SELECT column_name, udt_name, is_nullable, column_default
          FROM information_schema.columns
         WHERE table_schema = $1 AND table_name = $2
        """,
        [schema, table],
        log: false
      )

    Map.new(rows, fn [name, udt, nullable, default] ->
      {name, %{udt: udt, nullable: nullable == "YES", default: default}}
    end)
  end

  @compatible %{
    string: ~w(varchar text citext bpchar),
    binary_id: ~w(uuid),
    id: ~w(int8 int4 int2),
    integer: ~w(int8 int4 int2),
    float: ~w(float8 float4 numeric),
    decimal: ~w(numeric),
    boolean: ~w(bool),
    map: ~w(jsonb json),
    binary: ~w(bytea),
    date: ~w(date),
    time: ~w(time),
    time_usec: ~w(time),
    naive_datetime: ~w(timestamp timestamptz),
    naive_datetime_usec: ~w(timestamp timestamptz),
    utc_datetime: ~w(timestamp timestamptz),
    utc_datetime_usec: ~w(timestamp timestamptz)
  }

  defp compatible?({:array, inner}, "_" <> udt), do: compatible?(inner, udt)
  defp compatible?({:array, _}, _udt), do: false

  defp compatible?(type, udt) do
    case Ecto.Type.type(type) do
      {:array, _} = array -> compatible?(array, udt)
      base -> udt in Map.get(@compatible, base, [udt])
    end
  end

  # -------------------------------------------------------------------- events

  @doc """
  Every `Tejente.Shared.DomainEvent` module of the `*_contracts` apps must have
  `apps/<app>/test/fixtures/events/<name>.json` (plus optional `<name>.<variant>.json`
  for older payload shapes), and `from_map/1` must decode each of them: stored
  events are redelivered by newer code.
  """
  def events(root \\ File.cwd!(), events \\ nil) do
    events = events || contract_events()

    Enum.flat_map(events, fn {app, event} ->
      dir = Path.join([root, "apps", to_string(app), "test/fixtures/events"])
      name = event.name()

      files =
        Path.wildcard(Path.join(dir, "#{name}.json")) ++
          Path.wildcard(Path.join(dir, "#{name}.*.json"))

      if files == [] do
        [
          issue(
            :events,
            Path.join(dir, "#{name}.json"),
            nil,
            "#{inspect(event)} has no frozen payload fixture"
          )
        ]
      else
        Enum.flat_map(files, &decode(event, &1))
      end
    end)
  end

  defp decode(event, file) do
    with {:ok, map} <- Jason.decode(File.read!(file)),
         {:ok, %{__struct__: ^event}} <- safe_from_map(event, map) do
      []
    else
      other ->
        [
          issue(
            :events,
            file,
            nil,
            "#{inspect(event)}.from_map/1 cannot decode this stored payload (#{inspect(other)}): keep old fields optional or publish a new version"
          )
        ]
    end
  end

  # a from_map/1 without a matching clause raises: that is "cannot decode" too
  defp safe_from_map(event, map) do
    event.from_map(map)
  rescue
    error -> {:raised, error.__struct__}
  end

  defp contract_events do
    for {app, _, _} <- Application.loaded_applications(),
        String.ends_with?(to_string(app), "_contracts"),
        {:ok, modules} = :application.get_key(app, :modules),
        mod <- modules,
        Code.ensure_loaded?(mod),
        Tejente.Shared.DomainEvent in behaviours(mod),
        do: {app, mod}
  end

  defp behaviours(mod),
    do: mod.module_info(:attributes) |> Keyword.get_values(:behaviour) |> List.flatten()

  defp issue(check, path, line, message),
    do: %{check: check, path: path, line: line, message: message}
end
