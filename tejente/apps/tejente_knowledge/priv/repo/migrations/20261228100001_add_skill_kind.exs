defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.AddSkillKind do
  use Ecto.Migration

  # The system skill (SS1, SS2, ADR-083): a kind beside the object to find it and to keep one per network.
  # Expand only: the old release inserts without it and gets `area`, and the table keeps its rows.
  @prefix "knowledge"

  def change do
    alter table(:skills, prefix: @prefix) do
      # a constant default: no table rewrite
      # excellent_migrations:safety-assured-for-next-line column_added_with_default
      add :kind, :text, null: false, default: "area"
    end

    # excellent_migrations:safety-assured-for-next-line index_not_concurrently
    create unique_index(:skills, [:network_id],
             prefix: @prefix,
             where: "kind = 'system'",
             name: :skills_one_system
           )
  end
end
