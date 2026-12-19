defmodule Tejente.Networks.Shared.Infrastructure.Repo.Migrations.AddPointerSuggestionThreshold do
  use Ecto.Migration

  # The similarity of the pointer suggestions (ADR-064). Null = the fixed one of the core. Expand only; `change`
  # rolls back by dropping the column.
  def change do
    alter table(:settings, prefix: "networks") do
      add :pointer_suggestion_threshold, :float
    end
  end
end
