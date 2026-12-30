# The Elixir side of `scripts/bench_queries.sh`, which is how it is run (it starts the Postgres this talks to,
# on TEJENTE_BENCH_PORT, with its files in
# TEJENTE_BENCH_VAULT):
#
#     MIX_ENV=test mix run --no-start scripts/bench_queries.exs --size full --database tejente_bench --out DIR
#
# `TejenteWeb.Test.Bench` does the work. TEJENTE_BENCH_FAIL=<step> makes it fail when that step begins, to
# check what the script leaves behind.
alias Tejente.Knowledge.Shared.Infrastructure.DiskVault
alias TejenteWeb.Test.{Bench, BenchReport}

{opts, []} =
  OptionParser.parse!(System.argv(), strict: [size: :string, database: :string, out: :string])

database = Bench.check_name!(opts[:database])
size = String.to_existing_atom(opts[:size])
port = String.to_integer(System.fetch_env!("TEJENTE_BENCH_PORT"))

# nothing of this run goes to the server of the tests: every repo is moved to the container
for {app, repo} <- [
      {:tejente_networks, Tejente.Networks.Shared.Infrastructure.Repo},
      {:tejente_knowledge, Tejente.Knowledge.Shared.Infrastructure.Repo},
      {:tejente_accounts, Tejente.Accounts.Shared.Infrastructure.Repo},
      {:tejente_event_bus, Tejente.EventBus.TestRepo}
    ] do
  Application.put_env(
    app,
    repo,
    Keyword.merge(Application.get_env(app, repo, []),
      hostname: "127.0.0.1",
      port: port,
      database: database,
      pool: DBConnection.ConnectionPool,
      pool_size: 1
    ),
    persistent: true
  )
end

# the size of the vectors of production: the tests use a small one
if size == :full,
  do: Application.put_env(:tejente_knowledge, :embedding_dimensions, 1536, persistent: true)

# in the folder the script removes when it ends, whatever ends it
vault = System.fetch_env!("TEJENTE_BENCH_VAULT")

Application.put_env(:tejente_knowledge, DiskVault,
  dir: vault,
  key: :crypto.strong_rand_bytes(32)
)

composition = Application.get_env(:tejente_web, TejenteWeb.Composition, [])

Application.put_env(
  :tejente_web,
  TejenteWeb.Composition,
  Keyword.put(composition, :vault, DiskVault),
  persistent: true
)

# the application checks its database when it starts, so it is made first
Bench.create!(database)
{:ok, _} = Application.ensure_all_started(:tejente_web)
Logger.configure(level: :error)

fail = System.get_env("TEJENTE_BENCH_FAIL")

log = fn line ->
  IO.puts("bench " <> line)
  if fail && String.starts_with?(line, fail), do: raise("failing on purpose at #{line}")
end

try do
  # the database goes away with the container
  report = Bench.run(database: database, size: size, log: log, created: true)
  out = opts[:out]
  File.write!(Path.join(out, "report.txt"), BenchReport.text(report))
  File.write!(Path.join(out, "report.json"), JSON.encode!(report))
after
  File.rm_rf!(vault)
end
