defmodule Tejente.Knowledge.Shared.Infrastructure.TenantGuard do
  @moduledoc """
  Second barrier between networks (ADR-031, TN8): a query on a tenant table
  that does not filter by `network_id` is refused before it reaches the
  database. `Repo.prepare_query/3` runs `check_query!/1` on every Ecto query
  and `Sql` runs `check_sql!/1` on the SQL of the adapters. Queries of the
  instance itself opt out explicitly (`skip_network_guard: true`,
  `Sql.instance_rows/2`). Row Level Security is the third barrier.
  """

  defmodule MissingNetworkError do
    @moduledoc "A tenant table was queried without filtering by `network_id`."
    defexception [:message]
  end

  @tables ~w(events idempotency claims claim_states gaps disputes subscriptions import_jobs
             guide_examples usage_log question_cache edges vector_index lexical_index lexical_words lexical_words_pending
             notice_outbox network_status event_subscriptions documents handoffs
             ai_usage_log ai_budgets document_fragments claim_fragments work_items work_claims work_notes work_dependencies skills skill_versions skill_installs skill_refusals onboarding_choices pointers pointer_revisions pointer_links answer_verdicts entities entity_types entity_links entity_names entity_tombstones access_requests access_grants pending_trays pending_items pending_changes workflows workflow_versions cases vault_files vault_deletions vault_uploads vault_parts vault_shredded upload_claims storage_ledger secrets secret_pins secret_audit secret_requests workflow_follows workflow_mail workflow_mail_log external_systems external_system_pins external_system_history external_deliveries external_delivery_numbers forms form_versions form_submissions form_days form_links form_link_days network_exports)
  # The projection of the status stays: a deleted network must keep answering `:not_found`. The queue of
  # objects to remove from S3 stays until the job removes them.
  @kept ["network_status", "vault_deletions"]
  @sql_insert ~r/\bINSERT\s+INTO\s+knowledge\.(\w+)/i
  @sql_table ~r/knowledge\.(#{Enum.join(@tables, "|")})\b/

  @doc "The tables whose rows belong to a network."
  @spec tables() :: [String.t()]
  def tables, do: @tables

  @doc "The tables a network that is deleted leaves empty (TN10, TN13): all but its status and the queue of S3."
  @spec purged_tables() :: [String.t()]
  def purged_tables, do: @tables -- @kept

  @doc """
  Whether the SQL can add a row the delete of a network has to remove (TN13). Only an insert can: an update or
  a delete that crosses the purge waits for its rows, or finds none.
  """
  @spec adds_rows?(String.t()) :: boolean()
  def adds_rows?(sql),
    do: @sql_insert |> Regex.scan(sql) |> Enum.any?(fn [_, table] -> table not in @kept end)

  @doc "Raises unless every tenant table of the query is filtered by `network_id`."
  @spec check_query!(term()) :: :ok
  def check_query!(%Ecto.Query{} = query) do
    sources = [{0, query.from.source, query.from.prefix} | join_sources(query)]

    for {index, {table, _schema}, prefix} <- sources,
        prefix in [nil, "knowledge"],
        table in @tables,
        not filtered?(query, index) do
      raise MissingNetworkError, "query on #{table} without a network_id filter"
    end

    :ok
  end

  def check_query!(_other), do: :ok

  @doc "Raises when the SQL touches a tenant table and never mentions `network_id`."
  @spec check_sql!(String.t()) :: :ok
  def check_sql!(sql) do
    with [_, table] <- Regex.run(@sql_table, sql),
         false <- String.contains?(sql, "network_id") do
      raise MissingNetworkError, "SQL on #{table} without a network_id filter"
    else
      _ -> :ok
    end
  end

  defp join_sources(query) do
    query.joins
    |> Enum.with_index(1)
    |> Enum.flat_map(fn
      {%{source: {table, schema}, prefix: prefix}, index} -> [{index, {table, schema}, prefix}]
      _other -> []
    end)
  end

  # The binding is compared to a value in a `where`, or to another binding in a join condition.
  defp filtered?(query, index) do
    exprs = Enum.map(query.wheres, & &1.expr) ++ Enum.map(query.joins, & &1.on.expr)
    Enum.any?(exprs, &references_network?(&1, index))
  end

  defp references_network?(expr, index) do
    {_, found} =
      Macro.prewalk(expr, false, fn
        {{:., _, [{:&, _, [^index]}, :network_id]}, _, _} = node, _ -> {node, true}
        node, found -> {node, found}
      end)

    found
  end
end
