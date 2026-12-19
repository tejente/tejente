defmodule Tejente.Knowledge.Graph.Infrastructure.EctoDependencyGraph do
  @moduledoc """
  The dependency graph of a network. `walk` goes
  breadth first, one query per level, so each node appears once, by its
  shortest path. `has_path?` is a recursive query over the given link types.
  """
  @behaviour Tejente.Knowledge.Graph.Domain.DependencyGraph

  alias Tejente.Knowledge.Shared.Infrastructure.Sql

  # up to this many claims, the links of some areas are followed claim by claim
  @follow_up_to 5_000

  @impl true
  def exists?(reader, edge) do
    Sql.rows(
      """
      SELECT 1 FROM knowledge.edges
      WHERE network_id = $1 AND from_node = $2 AND to_node = $3 AND type = $4
      """,
      [Sql.network(reader), edge.from, edge.to, Atom.to_string(edge.type)]
    ) != []
  end

  @impl true
  def in_degrees(_reader, []), do: %{}

  def in_degrees(reader, nodes) do
    """
    SELECT e.to_node, c.area, c.data->'f'->>'visibility', count(DISTINCT e.from_node)
    FROM knowledge.edges e
    JOIN knowledge.claims c ON c.network_id = $1 AND c.id = e.from_node
    WHERE e.network_id = $1 AND e.to_node = ANY($2)
    GROUP BY 1, 2, 3
    """
    |> Sql.rows([Sql.network(reader), nodes])
    |> Enum.group_by(&hd/1, fn [_, area, visibility, count] ->
      %{area: area, visibility: visibility, count: count}
    end)
    |> Map.new(fn {node, groups} -> {node, Enum.sort_by(groups, &{&1.area, &1.visibility})} end)
  end

  # The claims are cut down to the three columns first: joining the whole rows carries `data` through
  # both joins (MG12).
  @impl true
  def area_link_counts(reader, types) do
    types = types && Enum.map(types, &Atom.to_string/1)

    rows =
      Sql.rows(
        """
        WITH c AS MATERIALIZED (
          SELECT id, area, data->'f'->>'visibility' AS visibility
          FROM knowledge.claims WHERE network_id = $1
        )
        SELECT cf.area, cf.visibility, ct.area, ct.visibility, count(*)
        FROM knowledge.edges e
        JOIN c cf ON cf.id = e.from_node
        JOIN c ct ON ct.id = e.to_node
        WHERE e.network_id = $1 AND ($2::text[] IS NULL OR e.type = ANY($2)) AND cf.area <> ct.area
        GROUP BY 1, 2, 3, 4
        """,
        [Sql.network(reader), types]
      )

    # sorted here: the database's collation need not order as the in-memory adapter does
    for [from_area, from_visibility, to_area, to_visibility, count] <- Enum.sort(rows) do
      %{
        from_area: from_area,
        from_visibility: from_visibility,
        to_area: to_area,
        to_visibility: to_visibility,
        count: count
      }
    end
  end

  @impl true
  def group_link_counts(_reader, [], _by), do: []

  def group_link_counts(reader, areas, by) do
    rows =
      case shape(reader, areas, by) do
        :follow -> Sql.rows(group_links_sql(:follow), [Sql.network(reader), areas, by == :tag])
        :pass -> Sql.rows(group_links_sql(:pass), [Sql.network(reader), areas])
      end

    # sorted here: the database's collation need not order as the in-memory adapter does
    for [from_area, from_tag, from_visibility, to_area, to_tag, to_visibility, count] <-
          Enum.sort(rows) do
      %{
        from_area: from_area,
        from_tag: from_tag,
        from_visibility: from_visibility,
        to_area: to_area,
        to_tag: to_tag,
        to_visibility: to_visibility,
        count: count
      }
    end
  end

  # Two shapes of the same answer, each the one that stays within MG12 on the F0 seed. `follow`
  # goes from the claims of the areas: what leaves them by the primary key, then what enters from
  # outside by `edges_to` (35-90 ms for the 2 500 claims of a leaf area). Its cost is a lookup per
  # link, so past a few thousand claims `pass` reads the links once against a slim copy of the
  # claims, as `area_link_counts` (150 ms for 17 500 claims, where `follow` took 400). `pass` does
  # not split by tag: by tag is for leaf areas.
  defp shape(_reader, _areas, :tag), do: :follow

  defp shape(reader, areas, :area) do
    [[held]] =
      Sql.rows(
        "SELECT count(*) FROM knowledge.claims WHERE network_id = $1 AND area = ANY($2)",
        [Sql.network(reader), areas]
      )

    up_to = Application.get_env(:tejente_knowledge, :follow_links_up_to, @follow_up_to)
    if held <= up_to, do: :follow, else: :pass
  end

  defp group_links_sql(:follow) do
    """
    SELECT a1, g1, v1, a2, g2, v2, count(*) FROM (
      SELECT cf.area AS a1, tf.tag AS g1, cf.data->'f'->>'visibility' AS v1,
               ct.area AS a2, tt.tag AS g2, ct.data->'f'->>'visibility' AS v2
        FROM knowledge.claims cf
        JOIN knowledge.edges e ON e.network_id = $1 AND e.from_node = cf.id
        JOIN knowledge.claims ct ON ct.network_id = $1 AND ct.id = e.to_node
        LEFT JOIN LATERAL (
          SELECT DISTINCT x.value AS tag FROM jsonb_array_elements_text(
            CASE WHEN jsonb_typeof(cf.data->'f'->'tags') = 'array'
                 THEN cf.data->'f'->'tags' ELSE '[]'::jsonb END) AS x(value)
        ) tf ON $3 AND cf.area = ANY($2)
        LEFT JOIN LATERAL (
          SELECT DISTINCT x.value AS tag FROM jsonb_array_elements_text(
            CASE WHEN jsonb_typeof(ct.data->'f'->'tags') = 'array'
                 THEN ct.data->'f'->'tags' ELSE '[]'::jsonb END) AS x(value)
        ) tt ON $3 AND ct.area = ANY($2)
        WHERE cf.network_id = $1 AND cf.area = ANY($2)
      UNION ALL
      SELECT cf.area AS a1, tf.tag AS g1, cf.data->'f'->>'visibility' AS v1,
               ct.area AS a2, tt.tag AS g2, ct.data->'f'->>'visibility' AS v2
        FROM knowledge.claims ct
        JOIN knowledge.edges e ON e.network_id = $1 AND e.to_node = ct.id
        JOIN knowledge.claims cf ON cf.network_id = $1 AND cf.id = e.from_node
        LEFT JOIN LATERAL (
          SELECT DISTINCT x.value AS tag FROM jsonb_array_elements_text(
            CASE WHEN jsonb_typeof(cf.data->'f'->'tags') = 'array'
                 THEN cf.data->'f'->'tags' ELSE '[]'::jsonb END) AS x(value)
        ) tf ON $3 AND cf.area = ANY($2)
        LEFT JOIN LATERAL (
          SELECT DISTINCT x.value AS tag FROM jsonb_array_elements_text(
            CASE WHEN jsonb_typeof(ct.data->'f'->'tags') = 'array'
                 THEN ct.data->'f'->'tags' ELSE '[]'::jsonb END) AS x(value)
        ) tt ON $3 AND ct.area = ANY($2)
        WHERE ct.network_id = $1 AND ct.area = ANY($2) AND NOT cf.area = ANY($2)
    ) link
    WHERE a1 <> a2 OR g1 IS DISTINCT FROM g2
    GROUP BY 1, 2, 3, 4, 5, 6
    """
  end

  defp group_links_sql(:pass) do
    """
    WITH c AS MATERIALIZED (
      SELECT id, area, data->'f'->>'visibility' AS visibility
      FROM knowledge.claims WHERE network_id = $1
    )
    SELECT cf.area, NULL, cf.visibility, ct.area, NULL, ct.visibility, count(*)
    FROM knowledge.edges e
    JOIN c cf ON cf.id = e.from_node
    JOIN c ct ON ct.id = e.to_node
    WHERE e.network_id = $1 AND (cf.area = ANY($2) OR ct.area = ANY($2)) AND cf.area <> ct.area
    GROUP BY 1, 2, 3, 4, 5, 6
    """
  end

  @impl true
  def add(tx, edge) do
    Sql.run(
      """
      INSERT INTO knowledge.edges (network_id, from_node, to_node, type) VALUES ($1, $2, $3, $4)
      ON CONFLICT DO NOTHING
      """,
      [Sql.network(tx), edge.from, edge.to, Atom.to_string(edge.type)]
    )

    :ok
  end

  @impl true
  def repoint(_tx, same, same), do: :ok

  def repoint(tx, from, to) do
    network = Sql.network(tx)

    Sql.run(
      """
      INSERT INTO knowledge.edges (network_id, from_node, to_node, type)
      SELECT $1, f, t, type FROM (
        SELECT seq, CASE WHEN from_node = $2 THEN $3 ELSE from_node END AS f,
               CASE WHEN to_node = $2 THEN $3 ELSE to_node END AS t, type
        FROM knowledge.edges WHERE network_id = $1 AND (from_node = $2 OR to_node = $2)
      ) moved WHERE f <> t ORDER BY seq
      ON CONFLICT DO NOTHING
      """,
      [network, from, to]
    )

    Sql.run(
      "DELETE FROM knowledge.edges WHERE network_id = $1 AND (from_node = $2 OR to_node = $2)",
      [network, from]
    )

    :ok
  end

  @impl true
  def frontier(_reader, [], _direction, _types), do: []

  def frontier(reader, nodes, direction, types) do
    {near, far} =
      if direction == :up, do: {"from_node", "to_node"}, else: {"to_node", "from_node"}

    """
    SELECT e.from_node, e.to_node, e.type, c.area, c.data->'f'->>'visibility'
    FROM knowledge.edges e
    JOIN knowledge.claims c ON c.network_id = $1 AND c.id = e.#{far}
    WHERE e.network_id = $1 AND e.#{near} = ANY($2) AND ($3::text[] IS NULL OR e.type = ANY($3))
    """
    |> Sql.rows([Sql.network(reader), nodes, types && Enum.map(types, &Atom.to_string/1)])
    |> Enum.map(fn [from, to, type, area, visibility] ->
      %{from: from, to: to, type: String.to_atom(type), area: area, visibility: visibility}
    end)
  end

  @impl true
  def walk(reader, start, opts), do: level(reader, [start], MapSet.new([start]), 1, opts, [])

  defp level(_reader, [], _visited, _depth, _opts, out), do: Enum.reverse(out)

  defp level(_reader, _frontier, _visited, depth, %{depth: max}, out) when depth > max,
    do: Enum.reverse(out)

  defp level(reader, frontier, visited, depth, opts, out) do
    edges = edges_around(reader, frontier, opts)
    edges = without(reader, edges, Map.get(opts, :except_areas, []))
    around = by_endpoint(edges, opts.direction)

    {next, visited, out} =
      Enum.reduce(frontier, {[], visited, out}, fn node, acc ->
        around |> Map.get(node, []) |> Enum.reduce(acc, &visit(&1, depth, &2))
      end)

    level(reader, Enum.reverse(next), visited, depth + 1, opts, out)
  end

  # the links that touch no claim of `areas`
  defp without(_reader, edges, []), do: edges

  defp without(reader, edges, areas) do
    ends = edges |> Enum.flat_map(&[&1.from, &1.to]) |> Enum.uniq()

    out =
      Sql.rows(
        "SELECT id FROM knowledge.claims WHERE network_id = $1 AND id = ANY($2) AND area = ANY($3)",
        [Sql.network(reader), ends, areas]
      )
      |> MapSet.new(fn [id] -> id end)

    Enum.reject(edges, &(&1.from in out or &1.to in out))
  end

  # `node => [{neighbour, edge}]` in the order of the edges, so a level costs its nodes plus its
  # edges: a hub has thousands of both.
  defp by_endpoint(edges, direction) do
    edges
    |> Enum.reverse()
    |> Enum.reduce(%{}, fn edge, around ->
      around
      |> step(direction != :up, edge.to, {edge.from, edge})
      |> step(direction != :down, edge.from, {edge.to, edge})
    end)
  end

  defp step(around, false, _node, _link), do: around
  defp step(around, true, node, link), do: Map.update(around, node, [link], &[link | &1])

  defp edges_around(reader, frontier, opts) do
    types = opts[:types] && Enum.map(opts.types, &Atom.to_string/1)

    """
    SELECT from_node, to_node, type FROM knowledge.edges
    WHERE network_id = $1
      AND ($2::text[] IS NULL OR type = ANY($2))
      AND (($3 AND from_node = ANY($5)) OR ($4 AND to_node = ANY($5)))
    ORDER BY seq
    """
    |> Sql.rows([
      Sql.network(reader),
      types,
      opts.direction != :down,
      opts.direction != :up,
      frontier
    ])
    |> Enum.map(fn [from, to, type] -> %{from: from, to: to, type: String.to_atom(type)} end)
  end

  defp visit({n, edge}, depth, {next, visited, out}) do
    if MapSet.member?(visited, n),
      do: {next, visited, out},
      else: {[n | next], MapSet.put(visited, n), [%{node: n, depth: depth, via: edge} | out]}
  end

  @impl true
  def reach(reader, node, types, depth) do
    types = types && Enum.map(types, &Atom.to_string/1)

    reader
    |> gather([node], MapSet.new([node]), types, depth)
    |> MapSet.delete(node)
    |> MapSet.to_list()
  end

  # One query per level for the ids alone: a hub reaches tens of thousands of claims.
  defp gather(_reader, frontier, seen, _types, depth) when frontier == [] or depth == 0, do: seen

  defp gather(reader, frontier, seen, types, depth) do
    next =
      for [from] <-
            Sql.rows(
              """
              SELECT DISTINCT from_node FROM knowledge.edges
              WHERE network_id = $1 AND to_node = ANY($3)
                AND ($2::text[] IS NULL OR type = ANY($2))
              """,
              [Sql.network(reader), types, frontier]
            ),
          not MapSet.member?(seen, from),
          do: from

    gather(reader, next, Enum.into(next, seen), types, depth - 1)
  end

  @impl true
  def has_path?(_reader, same, same, _types), do: false

  def has_path?(reader, from, to, types) do
    Sql.rows(
      """
      WITH RECURSIVE reach(node) AS (
        SELECT to_node FROM knowledge.edges
        WHERE network_id = $1 AND from_node = $2 AND type = ANY($4)
        UNION
        SELECT e.to_node FROM knowledge.edges e JOIN reach r ON e.from_node = r.node
        WHERE e.network_id = $1 AND e.type = ANY($4)
      )
      SELECT 1 FROM reach WHERE node = $3 LIMIT 1
      """,
      [Sql.network(reader), from, to, Enum.map(types, &Atom.to_string/1)]
    ) != []
  end
end
