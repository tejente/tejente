defmodule Tejente.Knowledge.Postgres.SchemaTest do
  @moduledoc "B1: the SQL schema of the Knowledge context (ports of adapters-pg/migrations/001…003)."
  use ExUnit.Case, async: true

  alias Ecto.Adapters.SQL.Sandbox
  alias Tejente.Knowledge.Shared.Infrastructure.Repo

  @moduletag :postgres

  setup do
    :ok = Sandbox.checkout(Repo)
  end

  defp columns(table) do
    %{rows: rows} =
      Repo.query!(
        "SELECT column_name FROM information_schema.columns WHERE table_schema = 'knowledge' AND table_name = $1",
        [table]
      )

    rows |> List.flatten() |> MapSet.new()
  end

  defp index_def(table, name) do
    %{rows: rows} =
      Repo.query!(
        "SELECT indexdef FROM pg_indexes WHERE schemaname = 'knowledge' AND tablename = $1 AND indexname = $2",
        [table, name]
      )

    case rows do
      [[definition]] -> definition
      [] -> nil
    end
  end

  defp primary_key(table) do
    %{rows: rows} =
      Repo.query!(
        """
        SELECT a.attname
        FROM pg_index i
        JOIN pg_attribute a ON a.attrelid = i.indrelid AND a.attnum = ANY (i.indkey)
        WHERE i.indrelid = ('knowledge.' || $1)::regclass AND i.indisprimary
        ORDER BY array_position(i.indkey::int[], a.attnum::int)
        """,
        [table]
      )

    List.flatten(rows)
  end

  test "the extensions of the search indexes are installed" do
    %{rows: rows} =
      Repo.query!("SELECT extname FROM pg_extension WHERE extname IN ('vector', 'unaccent')")

    assert rows |> List.flatten() |> Enum.sort() == ["unaccent", "vector"]
  end

  test "events carry the network and are indexed by stream and by area" do
    assert MapSet.subset?(
             MapSet.new(~w(seq network_id id type at actor area stream data)),
             columns("events")
           )

    assert index_def("events", "events_stream") =~ "(network_id, stream, seq)"
    assert index_def("events", "events_area") =~ "(network_id, area, seq)"
    assert primary_key("events") == ["seq"]
  end

  test "event ids and idempotency keys are unique per network" do
    assert index_def("events", "events_network_id_id_index") =~ "UNIQUE"
    assert primary_key("idempotency") == ["network_id", "key"]
    assert MapSet.member?(columns("idempotency"), "result")
  end

  test "claims are keyed by network and id, and indexed to filter, expire and find by source" do
    assert MapSet.subset?(
             MapSet.new(~w(network_id id seq area state valid_until source_location data)),
             columns("claims")
           )

    assert primary_key("claims") == ["network_id", "id"]
    assert index_def("claims", "claims_area_state") =~ "(network_id, area, state)"
    assert index_def("claims", "claims_expiry") =~ "(network_id, valid_until)"
    assert index_def("claims", "claims_expiry") =~ "WHERE (valid_until IS NOT NULL)"
    assert index_def("claims", "claims_source") =~ "(network_id, source_location)"
  end

  test "claim_states keep one snapshot per save, newest first per claim and per area" do
    assert MapSet.subset?(
             MapSet.new(~w(seq network_id id area recorded_at snapshot)),
             columns("claim_states")
           )

    assert primary_key("claim_states") == ["seq"]

    assert index_def("claim_states", "claim_states_id") =~
             "(network_id, id, recorded_at DESC, seq DESC)"

    assert index_def("claim_states", "claim_states_area") =~
             "(network_id, area, id, recorded_at DESC, seq DESC)"

    # CH5: the claims saved since a date are found without reading the older snapshots
    assert index_def("claim_states", "claim_states_recorded") =~ "(network_id, recorded_at, id)"
  end

  test "gaps, disputes and subscriptions are keyed by network and filter on partial indexes" do
    for table <- ~w(gaps disputes subscriptions),
        do: assert(primary_key(table) == ["network_id", "id"])

    assert MapSet.subset?(
             MapSet.new(~w(seq area state proposal data)),
             columns("gaps")
           )

    assert index_def("gaps", "gaps_area_state") =~ "(network_id, area, state)"
    assert index_def("gaps", "gaps_proposal") =~ "WHERE (proposal IS NOT NULL)"

    assert MapSet.subset?(
             MapSet.new(~w(claim against open escalates_at data)),
             columns("disputes")
           )

    for name <- ~w(disputes_claim disputes_against disputes_due),
        do: assert(index_def("disputes", name) =~ "WHERE open")

    assert index_def("disputes", "disputes_due") =~ "(network_id, escalates_at)"

    assert MapSet.subset?(
             MapSet.new(~w(recipient claim area target_key query_vector until data)),
             columns("subscriptions")
           )

    assert index_def("subscriptions", "subscriptions_same") =~
             "(network_id, recipient, target_key)"

    assert index_def("subscriptions", "subscriptions_claim") =~ "WHERE (claim IS NOT NULL)"
  end

  test "the query vector of a subscription has the configured dimensions" do
    %{rows: [[type]]} =
      Repo.query!("""
      SELECT format_type(atttypid, atttypmod) FROM pg_attribute
      WHERE attrelid = 'knowledge.subscriptions'::regclass AND attname = 'query_vector'
      """)

    assert type == "vector(#{Application.fetch_env!(:tejente_knowledge, :embedding_dimensions)})"
  end

  test "import jobs, guide examples, usage log and question cache are scoped by network" do
    assert primary_key("import_jobs") == ["network_id", "id"]
    assert index_def("import_jobs", "import_jobs_runnable") =~ "(network_id, seq)"
    assert index_def("import_jobs", "import_jobs_runnable") =~ "'pending'"

    assert primary_key("guide_examples") == ["seq"]
    assert index_def("guide_examples", "guide_examples_area") =~ "(network_id, area, seq DESC)"

    assert primary_key("usage_log") == ["seq"]

    assert MapSet.subset?(
             MapSet.new(~w(network_id at areas result_ids data)),
             columns("usage_log")
           )

    assert index_def("usage_log", "usage_log_at") =~ "(network_id, at)"

    assert primary_key("question_cache") == ["network_id", "claim", "version"]
  end

  test "edges are keyed by network and vector_index uses an HNSW index on cosine distance" do
    assert primary_key("edges") == ["network_id", "from_node", "to_node", "type"]
    assert index_def("edges", "edges_to") =~ "(network_id, to_node, type)"

    assert primary_key("vector_index") == ["network_id", "id"]

    assert index_def("vector_index", "vector_index_embedding") =~
             "USING hnsw (embedding vector_cosine_ops)"

    assert index_def("vector_index", "vector_index_area") =~ "(network_id, area, kind)"
    assert index_def("vector_index", "vector_index_model") =~ "(network_id, model)"
  end

  test "tejente_words lowercases and drops accents and punctuation" do
    %{rows: [[words]]} =
      Repo.query!("SELECT knowledge.tejente_words('\u00c1rbol, \u00d1and\u00fa!')")

    assert words == "arbol nandu "
  end

  test "lexical_index matches accent-insensitively through its generated tsvector and GIN index" do
    assert primary_key("lexical_index") == ["network_id", "id"]
    assert index_def("lexical_index", "lexical_index_tsv") =~ "USING gin (tsv)"

    Repo.query!(
      "INSERT INTO knowledge.lexical_index (network_id, id, text, meta) VALUES ('acme', 'c1', 'Reuni\u00f3n semanal', '{}')"
    )

    %{rows: rows} =
      Repo.query!(
        "SELECT id FROM knowledge.lexical_index WHERE tsv @@ plainto_tsquery('simple', knowledge.tejente_words('reunion'))"
      )

    assert rows == [["c1"]]
  end

  test "notices wait in their own outbox, unique per network, pending ones indexed" do
    assert MapSet.subset?(
             MapSet.new(~w(seq network_id id data delivered_at)),
             columns("notice_outbox")
           )

    assert primary_key("notice_outbox") == ["seq"]
    assert index_def("notice_outbox", "notice_outbox_network_id_id_index") =~ "UNIQUE"
    assert index_def("notice_outbox", "notice_outbox_pending") =~ "(network_id, seq)"
    assert index_def("notice_outbox", "notice_outbox_pending") =~ "WHERE (delivered_at IS NULL)"
  end

  test "network_status keeps one status per network, among the known ones" do
    assert primary_key("network_status") == ["network_id"]

    assert_raise Postgrex.Error, ~r/network_status_check/, fn ->
      Repo.query!(
        "INSERT INTO knowledge.network_status (network_id, status, updated_at) VALUES ('x', 'gone', now())"
      )
    end
  end
end
