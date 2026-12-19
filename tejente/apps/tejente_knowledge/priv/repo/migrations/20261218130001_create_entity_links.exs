defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreateEntityLinks do
  use Ecto.Migration

  # What hangs on an entity (SPRINT-022, ADR-060): the links from an entity to claims, works and gaps, and the
  # names an entity is called by (folded name, aliases and external identifier) so that `search` finds the
  # entities a question names with one indexed read, not a sweep. Two tenant tables under row level security
  # (ADR-031). The names of the entities that already exist are written here, with the fold of the domain
  # frozen in this migration. New tables, nothing old reads them: expand only.
  @prefix "knowledge"

  def change do
    create table(:entity_links, prefix: @prefix, primary_key: false) do
      add(:network_id, :text, null: false, primary_key: true)
      add(:entity_id, :text, null: false, primary_key: true)
      add(:type, :text, null: false, primary_key: true)
      add(:target_id, :text, null: false, primary_key: true)
      add(:seq, :bigint, generated: "ALWAYS AS IDENTITY")
    end

    # who hangs on a claim, a work or a gap: the reverse of the primary key
    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create(
      index(:entity_links, [:network_id, :type, :target_id],
        prefix: @prefix,
        name: :entity_links_target
      )
    )

    create table(:entity_names, prefix: @prefix, primary_key: false) do
      add(:network_id, :text, null: false, primary_key: true)
      add(:entity_id, :text, null: false, primary_key: true)
      add(:key, :text, null: false, primary_key: true)
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create(index(:entity_names, [:network_id, :key], prefix: @prefix, name: :entity_names_key))

    for table <- ~w(entity_links entity_names) do
      # excellent_migrations:safety-assured-for-next-line raw_sql_executed
      execute("ALTER TABLE knowledge.#{table} ENABLE ROW LEVEL SECURITY", "")
      # excellent_migrations:safety-assured-for-next-line raw_sql_executed
      execute("ALTER TABLE knowledge.#{table} FORCE ROW LEVEL SECURITY", "")

      # excellent_migrations:safety-assured-for-next-line raw_sql_executed
      execute(
        """
        CREATE POLICY tenant ON knowledge.#{table}
          USING (network_id = current_setting('app.network_id', true))
          WITH CHECK (network_id = current_setting('app.network_id', true))
        """,
        "DROP POLICY tenant ON knowledge.#{table}"
      )
    end

    # runs after the tables exist; rolling back drops them with their rows, so there is nothing to undo
    # excellent_migrations:safety-assured-for-next-line raw_sql_executed
    execute(&backfill_names/0, fn -> :ok end)
  end

  # The entities of SPRINT-021 have no names yet.
  defp backfill_names do
    %{rows: entities} = repo().query!("SELECT network_id, id, data FROM knowledge.entities")

    for [network, id, data] <- entities, key <- keys(data) do
      repo().query!(
        "INSERT INTO knowledge.entity_names (network_id, entity_id, key) VALUES ($1, $2, $3) ON CONFLICT DO NOTHING",
        [network, id, key]
      )
    end

    :ok
  end

  defp keys(%{"f" => fields}) do
    texts = [fields["name"] | List.wrap(fields["aliases"])] ++ [fields["external_id"]]

    texts
    |> Enum.filter(&is_binary/1)
    |> Enum.map(&fold/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
  end

  defp keys(_data), do: []

  defp fold(text) do
    text
    |> String.downcase()
    |> :unicode.characters_to_nfd_binary()
    |> String.replace(~r/\p{Mn}/u, "")
    |> String.replace(~r/[^[:alnum:]]+/u, " ")
    |> String.trim()
  end
end
