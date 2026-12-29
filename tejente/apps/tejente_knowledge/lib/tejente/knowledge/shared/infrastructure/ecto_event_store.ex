defmodule Tejente.Knowledge.Shared.Infrastructure.EctoEventStore do
  @moduledoc """
  Append-only domain events. The whole event lives in
  `data` so dates and atoms come back as they went in; the columns filter.
  `read` pages by `seq` and is lazy.
  """
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.EventStore

  alias Tejente.Knowledge.Shared.Domain.Tx
  alias Tejente.Knowledge.Shared.Infrastructure.{Codec, Sql}

  @page 500

  @impl true
  def append(_tx, []), do: :ok

  def append(%Tx{} = tx, events) do
    Sql.run(
      """
      INSERT INTO knowledge.events (network_id, id, type, at, actor, area, stream, data)
      SELECT $1, e.id, e.type, e.at, e.actor, e.area, e.stream, e.data
      FROM unnest($2::text[], $3::text[], $4::timestamptz[], $5::text[], $6::text[], $7::text[], $8::jsonb[])
           WITH ORDINALITY AS e(id, type, at, actor, area, stream, data, n)
      ORDER BY e.n
      """,
      [
        Tx.network_id(tx),
        Enum.map(events, & &1.id),
        Enum.map(events, & &1.type),
        Enum.map(events, & &1.at),
        Enum.map(events, & &1.actor),
        Enum.map(events, & &1[:area]),
        Enum.map(events, & &1.stream),
        Enum.map(events, &Codec.encode/1)
      ]
    )

    :ok
  end

  @impl true
  def read(scope, filter) do
    Stream.resource(
      fn -> 0 end,
      fn
        :done -> {:halt, :done}
        after_seq -> page(scope, filter, after_seq)
      end,
      fn _ -> :ok end
    )
  end

  @impl true
  def first_of(_scope, [], _types), do: %{}

  def first_of(scope, streams, types) do
    """
    SELECT DISTINCT ON (stream) data FROM knowledge.events
    WHERE network_id = $1 AND stream = ANY($2) AND ($3::text[] IS NULL OR type = ANY($3))
    ORDER BY stream, seq
    """
    |> Sql.rows([Sql.network(scope), streams, types])
    |> Map.new(fn [data] ->
      event = Codec.decode(data)
      {event.stream, event}
    end)
  end

  @impl true
  def changes_of(_scope, [], _types, _from), do: []

  def changes_of(scope, streams, types, from) do
    """
    SELECT data #- '{$am,data,$am,previous_text}' FROM knowledge.events
    WHERE network_id = $1 AND stream = ANY($2) AND type = ANY($3) AND at >= $4
    ORDER BY seq
    """
    |> Sql.objects([Sql.network(scope), streams, types, from])
  end

  @impl true
  def notes_of(_scope, [], _types, _keys, _per_stream), do: []

  def notes_of(scope, streams, types, keys, per_stream) do
    """
    SELECT data FROM (
      SELECT data, seq, row_number() OVER (PARTITION BY stream ORDER BY seq DESC) AS n
      FROM knowledge.events
      WHERE network_id = $1 AND stream = ANY($2) AND type = ANY($3)
        AND EXISTS (
          SELECT 1 FROM unnest($4::text[]) AS wanted(key)
          WHERE jsonb_typeof(data #> ARRAY['$am', 'data', '$am', wanted.key]) <> 'null')
    ) newest
    WHERE n <= $5
    ORDER BY seq DESC
    """
    |> Sql.objects([
      Sql.network(scope),
      streams,
      types,
      Enum.map(keys, &Atom.to_string/1),
      per_stream
    ])
  end

  @impl true
  def read_after(scope, after_seq, limit) do
    "SELECT seq, data FROM knowledge.events WHERE network_id = $1 AND seq > $2 ORDER BY seq LIMIT $3"
    |> Sql.rows([Sql.network(scope), after_seq, limit])
    |> Enum.map(fn [seq, data] -> %{seq: seq, event: Codec.decode(data)} end)
  end

  @impl true
  def recent(scope, f, limit) do
    """
    SELECT seq, data FROM knowledge.events
    WHERE network_id = $1
      AND ($2::text[] IS NULL OR type = ANY($2))
      AND ($3::timestamptz IS NULL OR at >= $3)
      AND ($5::text IS NULL OR actor = $5)
      AND (NOT $6::boolean OR NOT (data #> '{$am,data,$am}' ? 'human'))
    ORDER BY seq DESC LIMIT $4
    """
    |> Sql.rows([
      Sql.network(scope),
      f[:types],
      f[:from],
      limit,
      f[:actor],
      f[:agent_made] == true
    ])
    |> Enum.map(fn [seq, data] -> %{seq: seq, event: Codec.decode(data)} end)
  end

  @impl true
  def head(scope) do
    [[head]] =
      Sql.rows("SELECT coalesce(max(seq), 0) FROM knowledge.events WHERE network_id = $1", [
        Sql.network(scope)
      ])

    head
  end

  defp page(scope, f, after_seq) do
    rows =
      Sql.rows(
        """
        SELECT seq, data FROM knowledge.events
        WHERE network_id = $1 AND seq > $2
          AND ($3::text IS NULL OR stream = $3)
          AND ($4::text IS NULL OR area = $4)
          AND ($5::text[] IS NULL OR type = ANY($5))
          AND ($6::timestamptz IS NULL OR at >= $6)
          AND ($7::timestamptz IS NULL OR at <= $7)
        ORDER BY seq LIMIT #{@page}
        """,
        [Sql.network(scope), after_seq, f[:stream], f[:area], f[:types], f[:from], f[:until]]
      )

    events = Enum.map(rows, fn [_seq, data] -> Codec.decode(data) end)
    next = if length(rows) < @page, do: :done, else: rows |> List.last() |> hd()
    {events, next}
  end
end
