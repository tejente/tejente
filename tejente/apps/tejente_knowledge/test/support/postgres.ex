defmodule Tejente.Knowledge.Test.Postgres do
  @moduledoc """
  The Ecto adapters in a test world: real
  connections (no sandbox, so locks and transactions behave as in production)
  and every table emptied before each test. The doubles that are not
  persistence (LLM, embedder, vault, notifier, clock…) stay the in-memory ones.
  """
  alias Ecto.Adapters.SQL.Sandbox
  alias Tejente.Knowledge.Shared.Infrastructure.Repo

  @tables ~w(events idempotency claims claim_states gaps disputes subscriptions import_jobs
             guide_examples usage_log question_cache edges vector_index lexical_index lexical_words lexical_words_pending notice_outbox
             network_status event_subscriptions ai_usage_log ai_budgets document_fragments claim_fragments work_items work_claims work_notes work_dependencies skills skill_versions skill_installs skill_refusals onboarding_choices pointers pointer_revisions pointer_links answer_verdicts entities entity_types entity_links entity_names entity_tombstones documents handoffs access_requests access_grants pending_trays pending_items pending_changes workflows workflow_versions cases vault_files vault_deletions vault_uploads vault_parts vault_shredded upload_claims storage_ledger secrets secret_pins secret_audit secret_requests
             workflow_follows workflow_mail workflow_mail_log ai_credit_months
             external_systems external_system_pins external_system_history external_deliveries
             external_delivery_numbers forms form_versions form_submissions form_days form_links form_link_days network_exports)

  @doc "Use in `setup_all`: real connections for this (non-async) module, sandbox again afterwards."
  def real_connections do
    Sandbox.mode(Repo, :auto)
    ExUnit.Callbacks.on_exit(fn -> Sandbox.mode(Repo, :manual) end)
    :ok
  end

  @doc "Real connections from now until the caller says otherwise, for a test that sets them itself."
  def real_connections_for_a_test, do: Sandbox.mode(Repo, :auto)

  @doc "Empties every table of the Knowledge schema."
  def empty! do
    tables = Enum.map_join(@tables, ", ", &"knowledge.#{&1}")
    Repo.query!("TRUNCATE #{tables} RESTART IDENTITY")
    :ok
  end

  @doc "The Ecto adapters, keyed by `Deps` field; the clock stays the world's."
  def stores, do: Map.delete(Tejente.Knowledge.Infrastructure.Stores.postgres(), :clock)

  @doc "A fresh in-memory world (areas, actors, doubles) over empty Ecto stores: its deps and env."
  def world(opts \\ []) do
    w = Tejente.Knowledge.Test.Fixture.setup(opts)
    %{w | d: struct!(w.d, empty_stores())}
  end

  @doc "Empties the tables and returns the stores: what the scenarios put over the in-memory ones."
  def empty_stores do
    empty!()
    stores()
  end
end
