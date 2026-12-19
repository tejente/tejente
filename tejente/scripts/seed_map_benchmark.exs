# Benchmark data for the map (plan 2026-12-14-map-as-graph, F0; MG12): one network, `bench`, with
# 6 areas, 40 sub-areas, tags, 100 000 claims, 300 000 edges and mixed visibility, then the timing
# of the map reads. It writes to its own database, `tejente_bench` (TEJENTE_BENCH_DB, which
# must end in `_bench`), so development and test data are never touched.
#
#     mix run --no-start scripts/seed_map_benchmark.exs
#     TEJENTE_BENCH_RESET=1 mix run --no-start scripts/seed_map_benchmark.exs   # seed again from scratch
#
# The data is deterministic. Claims are inserted in SQL from one encoded `%Claim{}`; history,
# events and search indexes are left empty: the map reads do not use them.
#
# Local accounts to look at it in the web (this database only):
#   ana@bench.local (owns every area, sees everything) and pedro@bench.local (no roles: does not
#   see Finanzas nor claims restricted to it), both with the password below.

alias Tejente.Knowledge.Claims.Domain.Claim
alias Tejente.Knowledge.Graph.Application.{AreaLinks, FindPaths, Impact, Neighbourhood}
alias Tejente.Knowledge.History.Application.Trace
alias Tejente.Knowledge.Search.Application.{AreaOverview, TopClaims}
alias Tejente.Knowledge.Shared.Infrastructure.{Codec, Repo}
alias Tejente.Knowledge.Subscriptions.Application.ListAreas

database = System.get_env("TEJENTE_BENCH_DB", "tejente_bench")
String.ends_with?(database, "_bench") || raise "TEJENTE_BENCH_DB must end in _bench"

repos = [
  tejente_accounts: Tejente.Accounts.Shared.Infrastructure.Repo,
  tejente_networks: Tejente.Networks.Shared.Infrastructure.Repo,
  tejente_knowledge: Repo
]

for {app, repo} <- repos do
  Application.load(app)
  config = Application.get_env(app, repo, [])

  Application.put_env(
    app,
    repo,
    Keyword.merge(config, database: database, timeout: :timer.minutes(10), log: false)
  )
end

Logger.configure(level: :warning)

case Repo.__adapter__().storage_up(Application.get_env(:tejente_knowledge, Repo)) do
  :ok -> :ok
  {:error, :already_up} -> :ok
end

# migrate before the apps start: their outbox consumers need the tables
for {_app, repo} <- repos do
  {:ok, _, _} =
    Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :up, all: true, log: false))
end

for {app, _repo} <- repos, do: {:ok, _} = Application.ensure_all_started(app)

# as a release: every module loaded, so the timings do not include loading code
for {app, _repo} <- repos,
    do: :ok = Code.ensure_all_loaded(Application.spec(app, :modules))

network = "bench"
claims = 100_000
edges = 300_000
password = "bench-local-password"

top = [
  {"ingenieria", 7},
  {"operaciones", 7},
  {"finanzas", 7},
  {"personas", 7},
  {"ventas", 6},
  {"legal", 6}
]

leaves =
  for {parent, subs} <- top, i <- 1..subs, do: {"#{parent}-#{i}", parent}

areas =
  Enum.map(top, fn {id, _} ->
    visibility = if id == "finanzas", do: "role:finance", else: "internal"

    %{
      "id" => id,
      "owner" => "role:owner-#{id}",
      "policy" => %{"level" => "reviewed", "defaultVisibility" => visibility}
    }
  end) ++
    Enum.map(leaves, fn {id, parent} ->
      %{"id" => id, "parent" => parent, "owner" => "role:owner-#{parent}"}
    end)

admin = Tejente.Shared.Actor.system()

if Tejente.Networks.Networks.Application.LoadNetworkConfig.run(network) |> elem(0) == :error do
  {:ok, _} =
    Tejente.Networks.Networks.Application.CreateNetwork.run(%{
      actor: admin,
      id: network,
      name: "Banco de pruebas del mapa",
      settings: %{areas: areas}
    })

  owners = Enum.map(top, fn {id, _} -> "role:owner-#{id}" end)

  for {name, roles} <- [{"ana", ["role:finance" | owners]}, {"pedro", []}] do
    user_id = Ecto.UUID.generate()

    {:ok, _} =
      case Tejente.Accounts.Users.Application.RegisterUser.run(%{
             id: user_id,
             email: "#{name}@bench.local",
             password: password
           }) do
        {:error, reason} -> {:error, reason}
        _ -> {:ok, user_id}
      end

    :ok =
      case Tejente.Networks.Memberships.Application.AddMember.run(%{
             actor: admin,
             network: network,
             user_id: user_id,
             actor_id: name,
             kind: :person,
             roles: roles
           }) do
        {:error, reason} -> raise "cannot add #{name}: #{inspect(reason)}"
        _ -> :ok
      end
  end
end

query = fn sql, params -> Repo.query!(sql, params, timeout: :infinity) end

count = fn table ->
  %{rows: [[n]]} =
    query.("SELECT count(*) FROM knowledge.#{table} WHERE network_id = $1", [network])

  n
end

seeded? = count.("claims") == claims and count.("edges") == edges

if System.get_env("TEJENTE_BENCH_RESET") == "1" or not seeded? do
  IO.puts("Seeding #{claims} claims and #{edges} edges into #{database}…")

  captured = ~U[2026-12-01 09:00:00Z]

  template =
    Codec.encode(%Claim{
      id: "",
      area: "",
      owner: "",
      text: "",
      type: :rule,
      state: :active,
      visibility: "internal",
      author: "ana",
      valid_from: captured,
      scope: %{},
      source: %{
        mode: :reference,
        location: "",
        excerpt: nil,
        excerpt_fingerprint: "bench",
        captured_at: captured,
        vault_ref: nil,
        official: nil
      }
    })

  {:ok, _} =
    Repo.transaction(
      fn ->
        for table <- ~w(edges claims) do
          query.("DELETE FROM knowledge.#{table} WHERE network_id = $1", [network])
        end

        # claim n lives in sub-area n % 40, so a link 40·k claims back stays inside its sub-area
        query.(
          """
          INSERT INTO knowledge.claims (network_id, id, area, state, valid_until, source_location, data)
          SELECT $1, c.id, c.area, c.state, c.valid_until, c.location,
                 jsonb_set($2::jsonb, '{f}', ($2::jsonb -> 'f') || jsonb_build_object(
                   'id', c.id,
                   'area', c.area,
                   'owner', 'role:owner-' || split_part(c.area, '-', 1),
                   'text', 'Norma de prueba ' || c.n || ' sobre ' || coalesce(c.tag, 'asuntos varios')
                           || ' en ' || c.area || '.',
                   'state', jsonb_build_object('$a', c.state),
                   'visibility', c.visibility,
                   'tags', CASE WHEN c.tag IS NULL THEN NULL ELSE jsonb_build_array(c.tag) END,
                   'valid_until', CASE WHEN c.valid_until IS NULL THEN NULL ELSE
                     jsonb_build_object('$dt', to_char(c.valid_until AT TIME ZONE 'UTC',
                                                       'YYYY-MM-DD"T"HH24:MI:SS"Z"')) END,
                   'source', jsonb_set($2::jsonb #> '{f,source}', '{$am,location}', to_jsonb(c.location))
                 ))
          FROM (
            SELECT n,
                   'bench-' || lpad(n::text, 6, '0') AS id,
                   ($3::text[])[n % 40 + 1] AS area,
                   CASE WHEN n % 101 = 0 THEN 'archived' WHEN n % 33 = 0 THEN 'suspect'
                        ELSE 'active' END AS state,
                   CASE WHEN n % 10 = 3
                        THEN timestamptz '2027-01-01 00:00:00Z' + (n % 700) * interval '1 day' END AS valid_until,
                   CASE WHEN n % 20 = 0 THEN 'public' WHEN n % 20 IN (7, 14) THEN 'role:finance'
                        ELSE 'internal' END AS visibility,
                   CASE WHEN (n / 40) % 9 = 8 THEN NULL ELSE 'tema-' || ((n / 40) % 9 + 1) END AS tag,
                   'bench://documento/' || (n % 500) AS location
            FROM generate_series(1, $4::int) AS n
          ) c
          """,
          [network, template, Enum.map(leaves, &elem(&1, 0)), claims]
        )

        query.("SELECT setseed(0.42)", [])

        # Links always go from a newer claim to an older one, so there are no cycles.
        # Hubs: claim 1 has 10 000 dependents, claim 2 has 1 000, claims 3–12 have 200 each, and
        # the last claim relies on 200.
        query.(
          """
          INSERT INTO knowledge.edges (network_id, from_node, to_node, type)
          SELECT $1, 'bench-' || lpad(f::text, 6, '0'), 'bench-' || lpad(t::text, 6, '0'),
                 CASE WHEN h < 60 THEN 'depends_on' WHEN h < 80 THEN 'uses'
                      WHEN h < 95 THEN 'applies' ELSE 'translates' END
          FROM (
            SELECT f, t, abs(hashtext(f || ':' || t)) % 100 AS h
            FROM (
              SELECT f, t, min(rank) AS rank FROM (
                SELECT n AS f, 1 AS t, 0 AS rank FROM generate_series(2001, 12000) AS n
                UNION ALL
                SELECT n, 2, 0 FROM generate_series(12001, 13000) AS n
                UNION ALL
                SELECT 13000 + (hub - 3) * 200 + n, hub, 0
                FROM generate_series(3, 12) AS hub, generate_series(1, 200) AS n
                UNION ALL
                SELECT $2::int, $2::int - n * 37, 0 FROM generate_series(1, 200) AS n
                UNION ALL
                SELECT f,
                       CASE WHEN random() < 0.7 THEN f - 40 * (1 + floor(random() * ((f - 1) / 40))::int)
                            ELSE 1 + floor(random() * (f - 1))::int END,
                       1
                FROM (SELECT 41 + floor(random() * ($2::int - 40))::int AS f
                      FROM generate_series(1, $3::int + 40000)) AS r
              ) AS candidates
              GROUP BY f, t
            ) AS pairs
            ORDER BY rank, md5(f || ':' || t)
            LIMIT $3::int
          ) AS chosen
          """,
          [network, claims, edges]
        )
      end,
      timeout: :infinity
    )

  query.("ANALYZE knowledge.claims", [])
  query.("ANALYZE knowledge.edges", [])
end

IO.puts(
  "#{database}: #{count.("claims")} claims, #{count.("edges")} edges, #{length(areas)} areas"
)

# -- timings ---------------------------------------------------------------------

{:ok, config, _status} = TejenteWeb.Composition.load_config(network)
deps = TejenteWeb.Composition.deps(network, config)

measure = fn label, fun ->
  runs = for _ <- 1..5, do: :timer.tc(fun, :millisecond)
  times = runs |> Enum.map(&elem(&1, 0)) |> Enum.sort()
  {_, result} = hd(runs)
  median = Enum.at(times, 2)
  IO.puts("#{label}: median #{median} ms (min #{hd(times)}, max #{List.last(times)})")
  {median, result}
end

time = fn label, fun -> label |> measure.(fun) |> elem(1) end

print_paths = fn
  {:ok, %{paths: paths, hidden_paths: hidden}} ->
    IO.puts("  paths of #{inspect(Enum.map(paths, & &1.hops), charlists: :as_lists)} links, #{hidden} hidden")
    true

  {:error, error} ->
    IO.puts("  #{error.code}") == :ok
end

# MG12: a map read answers in under 300 ms on this data
budget = 300

over_budget =
  for member <- ["ana", "pedro"],
      {median, {:ok, result}} =
        measure.("AreaLinks as #{member}", fn -> AreaLinks.run(deps, member) end),
      IO.puts("  #{length(result.links)} area pairs, #{result.hidden} links hidden") == :ok,
      median >= budget,
      do: "AreaLinks as #{member}"

# the other read of the Mapa screen: every area with what it holds
over_budget =
  over_budget ++
    for member <- ["ana", "pedro"],
        {median, {:ok, _areas}} =
          measure.("ListAreas as #{member}", fn -> ListAreas.run(deps, member, %{depth: 10}) end),
        median >= budget,
        do: "ListAreas as #{member}"

# inside an area (MG3, MG4): a first-level area by sub-area and by tag, the sub-area of the biggest
# hub and an ordinary one; then the top claims of a whole first-level area, of a sub-area and of a tag
inside = [
  {"AreaOverview of ingenieria", AreaOverview, %{area: "ingenieria"}},
  {"AreaOverview of ingenieria by tag", AreaOverview, %{area: "ingenieria", by: :tag}},
  {"AreaOverview of ingenieria-2", AreaOverview, %{area: "ingenieria-2"}},
  {"AreaOverview of ventas-1", AreaOverview, %{area: "ventas-1"}},
  {"TopClaims of ingenieria", TopClaims, %{area: "ingenieria"}},
  {"TopClaims of ingenieria, group ingenieria-2", TopClaims,
   %{area: "ingenieria", group: {:sub_area, "ingenieria-2"}}},
  {"TopClaims of ingenieria-2, tag tema-1", TopClaims,
   %{area: "ingenieria-2", group: {:tag, "tema-1"}}}
]

over_budget =
  over_budget ++
    for member <- ["ana", "pedro"],
        {label, read, cmd} <- inside,
        label = "#{label} as #{member}",
        {median, {:ok, _}} = measure.(label, fn -> read.run(deps, member, cmd) end),
        median >= budget,
        do: label

# the worst cases of the neighbourhood (10 000 and 1 000 dependents, 200 claims relied on) and an
# ordinary claim
for member <- ["ana", "pedro"], id <- ~w(bench-000001 bench-000002 bench-100000 bench-050001) do
  label = "Neighbourhood of #{id} as #{member}"

  case time.(label, fn -> Neighbourhood.run(deps, member, %{id: id}) end) do
    {:ok, %{up: up, down: down}} ->
      IO.puts("  relies on #{up.total}, used by #{down.total} (#{down.hidden} hidden)")

    {:error, error} ->
      IO.puts("  #{error.code}")
  end
end

# the path between two claims (MG6): towards both hubs, between ordinary claims, from the claim
# that relies on 200, and pairs with no path, where the search runs to the depth from both ends
paths = [
  {"bench-100000", "bench-000001"},
  {"bench-100000", "bench-000002"},
  {"bench-100000", "bench-000013"},
  {"bench-050001", "bench-000001"},
  # ten links apart, and one with no path that still has to be searched to the depth
  {"bench-100000", "bench-019186"},
  {"bench-100000", "bench-010530"},
  {"bench-099999", "bench-050001"},
  {"bench-100000", "bench-099999"},
  {"bench-000001", "bench-100000"}
]

over_budget =
  over_budget ++
    for member <- ["ana", "pedro"],
        {from, to} <- paths,
        label = "FindPaths #{from} to #{to} as #{member}",
        {median, result} =
          measure.(label, fn -> FindPaths.run(deps, member, %{from: from, to: to}) end),
        print_paths.(result),
        median >= budget,
        do: label

# the preview of a change (MG7), on the map and on the claim's page: counts over the whole walk of
# the two biggest hubs
for member <- ["ana", "pedro"], id <- ~w(bench-000001 bench-000002) do
  {:ok, found} =
    time.("Impact of #{id} as #{member}", fn -> Impact.run(deps, member, %{id: id}) end)

  IO.puts("  #{found.claims} claims in #{found.areas} areas, #{found.hidden} hidden")
end

# the same walk listed claim by claim, as `trace` does
{:ok, trace} =
  time.("Trace of bench-000001 to depth 10 as ana", fn ->
    Trace.run(deps, "ana", %{id: "bench-000001", direction: :down, depth: 10})
  end)

IO.puts("  #{length(trace.nodes)} nodes")

# last, so a slow read does not hide the other timings
if over_budget != [],
  do: raise("MG12: #{budget} ms or more: #{Enum.join(over_budget, ", ")}")

IO.puts("MG12: the reads of the map screens under #{budget} ms")
