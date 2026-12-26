defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.AddFragmentPageAndExcerpt do
  use Ecto.Migration

  # SPRINT-084 (EV2, EV5, ADR-098): the page a fragment is on, for documents whose reader gives pages, and
  # the literal excerpt each claim link was made from. Both nullable and with no default: the rows that
  # exist stay as they are and the previous release does not read them. Expand only.
  @prefix "knowledge"

  def change do
    alter table(:document_fragments, prefix: @prefix) do
      add :page, :integer, null: true
    end

    alter table(:claim_fragments, prefix: @prefix) do
      add :excerpt, :text, null: true
    end
  end
end
