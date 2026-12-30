defmodule Tejente.Knowledge.Forms.Infrastructure.EctoFormStore do
  @moduledoc """
  Forms in PostgreSQL: the object in `data`, what queries filter by beside it. The data of a submission is
  only in the column `content`, which removing it sets to NULL; it is written with no query log.
  """
  @behaviour Tejente.Knowledge.Forms.Domain.FormStore

  alias Tejente.Knowledge.Shared.Infrastructure.{Codec, Sql}

  @no_day %{sent: 0, told_near: false, told_full: false}

  @impl true
  def get(reader, id) do
    one(
      "SELECT data FROM knowledge.forms WHERE network_id = $1 AND id = $2" <>
        Sql.for_update(reader),
      [Sql.network(reader), id]
    )
  end

  @impl true
  def list(reader, filter) do
    Sql.objects(
      """
      SELECT data FROM knowledge.forms
      WHERE network_id = $1
        AND ($2::text[] IS NULL OR area = ANY($2))
        AND ($3::text[] IS NULL OR state = ANY($3))
        AND ($4::text[] IS NULL OR id = ANY($4))
      ORDER BY seq
      """ <> Sql.for_update(reader),
      [Sql.network(reader), filter[:areas], strings(filter[:states]), filter[:ids]]
    )
  end

  @impl true
  def save(tx, form) do
    Sql.run(
      """
      INSERT INTO knowledge.forms (network_id, id, area, state, data) VALUES ($1, $2, $3, $4, $5)
      ON CONFLICT (network_id, id) DO UPDATE SET area = $3, state = $4, data = $5
      """,
      [Sql.network(tx), form.id, form.area, Atom.to_string(form.state), Codec.encode(form)]
    )

    :ok
  end

  @impl true
  def get_version(reader, form_id, number) do
    one(
      "SELECT data FROM knowledge.form_versions WHERE network_id = $1 AND form_id = $2 AND number = $3" <>
        Sql.for_update(reader),
      [Sql.network(reader), form_id, number]
    )
  end

  @impl true
  def versions(reader, form_id) do
    Sql.objects(
      "SELECT data FROM knowledge.form_versions WHERE network_id = $1 AND form_id = $2 ORDER BY number" <>
        Sql.for_update(reader),
      [Sql.network(reader), form_id]
    )
  end

  @impl true
  def save_version(tx, version) do
    Sql.run(
      """
      INSERT INTO knowledge.form_versions (network_id, form_id, number, data) VALUES ($1, $2, $3, $4)
      ON CONFLICT (network_id, form_id, number) DO UPDATE SET data = $4
      """,
      [Sql.network(tx), version.form_id, version.number, Codec.encode(version)]
    )

    :ok
  end

  @impl true
  def get_submission(reader, id) do
    case Sql.rows(
           "SELECT data, content FROM knowledge.form_submissions WHERE network_id = $1 AND id = $2" <>
             Sql.for_update(reader),
           [Sql.network(reader), id]
         ) do
      [[data, content]] -> submission(data, content)
      [] -> nil
    end
  end

  @impl true
  def submission_of_case(reader, case_id) do
    case Sql.rows(
           "SELECT data, content FROM knowledge.form_submissions WHERE network_id = $1 AND case_id = $2" <>
             Sql.for_update(reader),
           [Sql.network(reader), case_id]
         ) do
      [[data, content]] -> submission(data, content)
      [] -> nil
    end
  end

  @impl true
  def code_taken?(reader, form_id, code) do
    Sql.rows(
      "SELECT 1 FROM knowledge.form_submissions WHERE network_id = $1 AND form_id = $2 AND case_code = $3",
      [Sql.network(reader), form_id, code]
    ) != []
  end

  @impl true
  def list_submissions(reader, page) do
    """
    SELECT seq, data, content FROM knowledge.form_submissions
    WHERE network_id = $1 AND form_id = $2
      AND ($3::text[] IS NULL OR state = ANY($3))
      AND ($4::text IS NULL OR origin = $4)
      AND ($5::timestamptz IS NULL OR submitted_at >= $5)
      AND ($6::timestamptz IS NULL OR submitted_at <= $6)
      AND ($7::bigint IS NULL OR seq < $7)
      AND ($9::text IS NULL OR link_id = $9)
    ORDER BY seq DESC
    LIMIT $8
    """
    |> Sql.rows([
      Sql.network(reader),
      page.form_id,
      strings(page[:states]),
      page[:origin] && Atom.to_string(page.origin),
      page[:since],
      page[:until],
      page[:before],
      page.limit,
      page[:link]
    ])
    |> Enum.map(fn [seq, data, content] ->
      %{seq: seq, submission: submission(data, content)}
    end)
  end

  @impl true
  def count_held(reader, area) do
    [[count]] =
      Sql.rows(
        """
        SELECT count(*) FROM knowledge.form_submissions
        WHERE network_id = $1 AND area = $2 AND content IS NOT NULL
        """,
        [Sql.network(reader), area]
      )

    count
  end

  @impl true
  def save_submission(tx, s) do
    Sql.run(
      """
      INSERT INTO knowledge.form_submissions
        (network_id, id, form_id, area, state, origin, submitted_at, marked_at, data, content,
         case_id, case_code, link_id)
      VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13)
      ON CONFLICT (network_id, id) DO UPDATE
        SET state = $5, marked_at = $8, data = $9, content = $10, case_id = $11, case_code = $12
      """,
      [
        Sql.network(tx),
        s.id,
        s.form_id,
        s.area,
        Atom.to_string(s.state),
        Atom.to_string(s.origin),
        s.submitted_at,
        s.spam_at,
        Codec.encode_without(s, [:data]),
        s.data,
        s.case_id,
        s.case_code,
        s.link_id
      ],
      log: false
    )

    :ok
  end

  @impl true
  def waiting(reader, filter) do
    """
    SELECT form_id, area, count(*), min(submitted_at) FROM knowledge.form_submissions
    WHERE network_id = $1 AND state = 'received'
      AND ($2::text[] IS NULL OR area = ANY($2))
      AND ($3::text[] IS NULL OR form_id = ANY($3))
    GROUP BY form_id, area
    ORDER BY min(seq)
    """
    |> Sql.rows([Sql.network(reader), filter[:areas], filter[:ids]])
    |> Enum.map(fn [form_id, area, count, since] ->
      %{form_id: form_id, area: area, count: count, since: since}
    end)
  end

  @impl true
  def unpurged_spam(reader, marked_by) do
    """
    SELECT data, content FROM knowledge.form_submissions
    WHERE network_id = $1 AND state = 'spam' AND content IS NOT NULL AND marked_at <= $2
    ORDER BY marked_at, seq LIMIT 500
    """
    |> Sql.rows([Sql.network(reader), marked_by])
    |> Enum.map(fn [data, content] -> submission(data, content) end)
  end

  @impl true
  def day(reader, form_id, date) do
    case Sql.rows(
           "SELECT sent, told_near, told_full FROM knowledge.form_days WHERE network_id = $1 AND form_id = $2 AND day = $3" <>
             Sql.for_update(reader),
           [Sql.network(reader), form_id, date]
         ) do
      [[sent, near, full]] -> %{sent: sent, told_near: near, told_full: full}
      [] -> @no_day
    end
  end

  @impl true
  def save_day(tx, form_id, date, day) do
    Sql.run(
      """
      INSERT INTO knowledge.form_days (network_id, form_id, day, sent, told_near, told_full)
      VALUES ($1, $2, $3, $4, $5, $6)
      ON CONFLICT (network_id, form_id, day) DO UPDATE SET sent = $4, told_near = $5, told_full = $6
      """,
      [Sql.network(tx), form_id, date, day.sent, day.told_near, day.told_full]
    )

    :ok
  end

  @impl true
  def get_link(reader, id), do: link(reader, "id = $2", id, Sql.for_update(reader))

  # the token is looked for by its hash, and no query log carries even that
  @impl true
  def find_link(reader, hash), do: link(reader, "token_hash = $2", hash, Sql.for_update(reader))

  @impl true
  def list_links(reader, form_id) do
    """
    SELECT data, token_hash FROM knowledge.form_links
    WHERE network_id = $1 AND form_id = $2 ORDER BY seq
    """
    |> Kernel.<>(Sql.for_update(reader))
    |> Sql.rows([Sql.network(reader), form_id])
    |> Enum.map(&link_of/1)
  end

  @impl true
  def save_link(tx, link) do
    Sql.run(
      """
      INSERT INTO knowledge.form_links (network_id, id, form_id, token_hash, data)
      VALUES ($1, $2, $3, $4, $5)
      ON CONFLICT (network_id, id) DO UPDATE SET data = $5
      """,
      [
        Sql.network(tx),
        link.id,
        link.form_id,
        link.token_hash,
        Codec.encode_without(link, [:token_hash])
      ],
      log: false
    )

    :ok
  end

  @impl true
  def link_day(reader, link_id, date) do
    case Sql.rows(
           "SELECT sent, told_near, told_full FROM knowledge.form_link_days WHERE network_id = $1 AND link_id = $2 AND day = $3" <>
             Sql.for_update(reader),
           [Sql.network(reader), link_id, date]
         ) do
      [[sent, near, full]] -> %{sent: sent, told_near: near, told_full: full}
      [] -> @no_day
    end
  end

  @impl true
  def link_days(_reader, [], _date), do: %{}

  def link_days(reader, link_ids, date) do
    rows =
      Sql.rows(
        "SELECT link_id, sent, told_near, told_full FROM knowledge.form_link_days WHERE network_id = $1 AND link_id = ANY($2) AND day = $3",
        [Sql.network(reader), link_ids, date]
      )

    Map.new(rows, fn [id, sent, near, full] ->
      {id, %{sent: sent, told_near: near, told_full: full}}
    end)
  end

  @impl true
  def save_link_day(tx, link_id, date, day) do
    Sql.run(
      """
      INSERT INTO knowledge.form_link_days (network_id, link_id, day, sent, told_near, told_full)
      VALUES ($1, $2, $3, $4, $5, $6)
      ON CONFLICT (network_id, link_id, day) DO UPDATE SET sent = $4, told_near = $5, told_full = $6
      """,
      [Sql.network(tx), link_id, date, day.sent, day.told_near, day.told_full]
    )

    :ok
  end

  defp link(reader, where, value, for_update) do
    sql =
      "SELECT data, token_hash FROM knowledge.form_links WHERE network_id = $1 AND " <>
        where <> for_update

    case Sql.rows(sql, [Sql.network(reader), value], log: false) do
      [row] -> link_of(row)
      [] -> nil
    end
  end

  defp link_of([data, hash]), do: struct!(Codec.decode(data), token_hash: hash)

  # `struct!` puts back `data` as nil, and the column gives it
  defp submission(data, content), do: struct!(Codec.decode(data), data: content)

  defp one(sql, params) do
    case Sql.objects(sql, params) do
      [found] -> found
      [] -> nil
    end
  end

  defp strings(nil), do: nil
  defp strings(atoms), do: Enum.map(atoms, &Atom.to_string/1)
end
