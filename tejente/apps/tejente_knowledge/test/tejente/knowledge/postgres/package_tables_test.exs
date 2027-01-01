defmodule Tejente.Knowledge.Postgres.PackageTablesTest do
  use Tejente.Knowledge.Test.DataCase, async: true

  alias Tejente.Knowledge.Entities.Domain.Entity
  alias Tejente.Knowledge.Gaps.Domain.Gap
  alias Tejente.Knowledge.Shared.Infrastructure.{Codec, PackageTables, TenantGuard}
  alias Tejente.Knowledge.Subscriptions.Domain.Subscription
  alias Tejente.Knowledge.Work.Domain.Work
  alias Tejente.Shared.NetworkPackage.Classification

  defp rows(sql), do: Repo.query!(sql).rows

  defp columns do
    for [table, column] <-
          rows("""
          SELECT table_name, column_name FROM information_schema.columns
          WHERE table_schema = 'knowledge' ORDER BY table_name, ordinal_position
          """),
        table in TenantGuard.tables(),
        reduce: %{} do
      tables -> Map.update(tables, "knowledge." <> table, [column], &(&1 ++ [column]))
    end
  end

  defp table(name), do: Enum.find(PackageTables.tables(), &(&1.name == "knowledge." <> name))
  defp travelling, do: Enum.filter(PackageTables.tables(), &(&1.class == :travels))

  test "NP2 every tenant table and every column of the ones that travel has a class" do
    assert map_size(columns()) == length(TenantGuard.tables())
    assert Classification.gaps(PackageTables.tables(), columns()) == []
  end

  test "NP2 a table added to the tenant tables, or a column added to one that travels, is a gap" do
    schema =
      columns()
      |> Map.put("knowledge.new_table", ["network_id"])
      |> Map.update!("knowledge.claims", &(&1 ++ ["new_column"]))

    assert Classification.gaps(PackageTables.tables(), schema) == [
             {:unclassified_table, "knowledge.new_table"},
             {:unclassified_column, "knowledge.claims", "new_column"}
           ]
  end

  test "NP2 a table with a network_id that the guard does not know fails" do
    with_network =
      for [table] <-
            rows("""
            SELECT table_name FROM information_schema.columns
            WHERE table_schema = 'knowledge' AND column_name = 'network_id'
            """),
          do: table

    assert with_network -- TenantGuard.tables() == []
  end

  test "NP3 no bytes and no column named as a secret travel as they are" do
    bytes =
      for [table, column] <-
            rows("""
            SELECT table_name, column_name FROM information_schema.columns
            WHERE table_schema = 'knowledge' AND data_type = 'bytea'
            """),
          do: {"knowledge." <> table, column}

    for table <- travelling(), column <- table.columns do
      refute {table.name, column} in bytes
      refute column =~ ~r/secret|token|sealed|cipher|pin|salt|wrapped|key_id|ip_hash|user_id/
    end
  end

  test "NP3 what holds secrets, keys, mail queues, usage and vault records is left out" do
    for name <-
          ~w(idempotency usage_log ai_usage_log ai_budgets notice_outbox event_subscriptions
                   skill_installs skill_refusals vault_files vault_deletions vault_uploads vault_parts
                   vault_shredded upload_claims secrets secret_pins secret_audit secret_requests
                   workflow_mail workflow_mail_log external_system_pins external_system_history
                   external_deliveries external_delivery_numbers form_days form_links form_link_days) do
      assert table(name).class == :left_out, name
    end

    for name <- ~w(question_cache answer_verdicts vector_index lexical_index lexical_words
                   lexical_words_pending pending_trays pending_items pending_changes storage_ledger
                   work_claims network_status) do
      assert table(name).class == :rebuilt, name
    end

    assert table("external_systems").carried_as["confirmed_sealed"] |> elem(0) == "address"
    assert Map.has_key?(table("external_systems").left_out, "draft_sealed")
    assert table("workflow_follows").class == :travels
    assert table("subscriptions").class == :travels
  end

  test "NP2 a table that travels keeps its ids: its key has the network, or is a number given again" do
    keys =
      rows("""
      SELECT c.relname, a.attname FROM pg_index i
      JOIN pg_class c ON c.oid = i.indrelid
      JOIN pg_namespace n ON n.oid = c.relnamespace
      JOIN pg_attribute a ON a.attrelid = c.oid AND a.attnum = ANY(i.indkey)
      WHERE n.nspname = 'knowledge' AND i.indisprimary
      """)
      |> Enum.group_by(fn [table, _] -> "knowledge." <> table end, fn [_, column] -> column end)

    for table <- travelling() do
      key = Map.fetch!(keys, table.name)
      assert "network_id" in table.columns
      assert "network_id" in key or Enum.all?(key, &Map.has_key?(table.left_out, &1)), table.name
    end
  end

  test "NP2 no number given by a sequence of the instance travels" do
    numbered =
      for [table, column] <-
            rows("""
            SELECT table_name, column_name FROM information_schema.columns
            WHERE table_schema = 'knowledge'
              AND (is_identity = 'YES' OR column_default LIKE 'nextval%')
            """),
          do: {"knowledge." <> table, column}

    for table <- travelling(), column <- table.columns do
      refute {table.name, column} in numbered
    end
  end

  # what the store writes, as it reads it back from `jsonb`
  defp stored(term), do: term |> Codec.encode() |> JSON.encode!() |> JSON.decode!()

  defp carried(table, term),
    do: table(table) |> Classification.redact("data", stored(term)) |> Codec.decode()

  test "NP4 the lease of a work, which a key of this instance holds, does not travel" do
    work =
      struct(Work,
        id: "w1",
        title: "t",
        claim: %{
          actor_id: "ana",
          key_id: "key-1",
          key: "laptop",
          expires_at: ~U[2027-01-01 00:00:00Z]
        }
      )

    assert %Work{claim: nil, title: "t"} = carried("work_items", work)
  end

  test "NP4 the vectors of a gap and of a subscription to a query are rebuilt, not carried" do
    gap = struct(Gap, id: "g1", question: "q", vector: [0.5, 0.25], vector_model: "m")
    assert %Gap{vector: nil, question: "q"} = carried("gaps", gap)

    target = %{query: "q", vector: [0.5], model: "m", areas: nil}
    sub = %Subscription{id: "s1", recipient: "ana", target: target}
    assert %Subscription{target: kept} = carried("subscriptions", sub)
    assert kept == %{query: "q", model: "m", areas: nil}

    claim = %Subscription{id: "s2", recipient: "ana", target: %{claim: "c1"}}
    assert carried("subscriptions", claim) == claim
  end

  test "NP4 the address an entity of an earlier release kept does not travel" do
    entity = struct(Entity, id: "e1", webhook_url: "https://hooks.example/T0KEN")
    assert %Entity{webhook_url: nil, id: "e1"} = carried("entities", entity)
  end
end
