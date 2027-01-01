defmodule Tejente.Knowledge.Entities.Infrastructure.EctoEntityPurge do
  @moduledoc """
  The purge of an entity on Postgres (EN21): every table of the network that could keep text derived from the
  deleted claims or from the entity is cleaned inside the transaction of the deletion. `inventory/0` classifies
  **every** tenant table (a test fails when a new one is in no list), so a new table with derived text cannot be
  forgotten: whoever adds it has to say what the purge does with it.

  What is matched is an id (`claim_…`, `entity_…`) or, for the examples of an area that carry text and no id,
  the exact text. Events are never deleted: the events of the streams of the deleted claims, entities and
  disputes keep their id, type, time, actor and area and lose their payload, which becomes `%{purged: true}`
  (the history of other streams reads the log in order). Nothing outside this network is read or written, and
  no external call is made (ADR-009): the vault holds the documents of custody and is not touched.
  """
  @behaviour Tejente.Knowledge.Entities.Domain.EntityPurge

  # A name of fewer letters would take away questions that only look like it
  @min_name 3

  alias Tejente.Knowledge.Shared.Infrastructure.{Codec, Sql}
  alias Tejente.Knowledge.Work.Domain.Work

  # `table => {what the purge does, why}`. `:purged` removes rows, `:neutralized` replaces the payload,
  # `:unlinked` removes the reference and keeps the row, `:tombstone` is the record of the deletion itself
  # and `:none` has no text derived from claims or entities.
  @inventory %{
    "vault_files" =>
      {:none, "the records of the files of the vault on S3: documents of custody are not touched"},
    "secrets" =>
      {:none,
       "one-time secrets: the subject is what its sender typed, as the title of a work, and the content is encrypted in the browser"},
    "secret_pins" => {:none, "hashes of the PINs of the pickup of secrets: no text"},
    "secret_requests" =>
      {:none,
       "requested secrets: the subject is what the requester typed, as the title of a work, and the content is encrypted"},
    "secret_audit" =>
      {:none, "who sent and collected which secret: the sender's own subject, no claim text"},
    "external_systems" =>
      {:none,
       "external systems: the name its administrator typed, areas and dates, the address and secret sealed; no entity data"},
    "external_system_pins" => {:none, "hashes of the PINs that confirm a system: no text"},
    "external_system_history" => {:none, "who did what to which system and when: no text"},
    "external_deliveries" =>
      {:none, "the notices to external systems and their log: ids, names of events and results"},
    "external_delivery_numbers" => {:none, "the last number of the notices of each case"},
    "vault_shredded" => {:none, "refs of files shredded on S3: a hash, no text"},
    "vault_deletions" => {:none, "names of objects to be removed from S3: no text"},
    "vault_uploads" => {:none, "uploads with parts being sent: ids and a time, no text"},
    "vault_parts" => {:none, "where the parts of uploads are in S3: names and sizes, no text"},
    "storage_ledger" => {:none, "how many bytes each file takes: a hash and a size, no text"},
    "upload_claims" => {:none, "who is completing an upload: ids and a time, no text"},
    "events" =>
      {:neutralized,
       "events of the streams of the deleted claims, entities and disputes keep their place in the log with a payload with no text"},
    "claims" => {:purged, "the exclusive claims"},
    "claim_states" => {:purged, "the history of each deleted claim"},
    "vector_index" => {:purged, "the vector of each deleted claim and of its phrasings"},
    "lexical_index" => {:purged, "the text of each deleted claim and of its phrasings"},
    "lexical_words" =>
      {:purged,
       "the words of those texts: the trigger of `lexical_index` removes them with their rows"},
    "lexical_words_pending" =>
      {:purged,
       "ids of texts with no words yet: the trigger of `lexical_index` removes them with their rows"},
    "question_cache" => {:purged, "the phrasings generated for each deleted claim"},
    "answer_verdicts" => {:purged, "the verdicts of the answer judge on each deleted claim"},
    "claim_fragments" =>
      {:purged,
       "the links of the deleted claims to fragments of documents, with the literal excerpt each one keeps; the fragments and the documents of custody stay"},
    "document_fragments" =>
      {:none, "text of the documents of custody, not of claims: the documents are not touched"},
    "work_dependencies" =>
      {:none,
       "which work waits for which, and who said it, when and why: kept as the notes of a work are"},
    "usage_log" =>
      {:purged,
       "the uses (question and results) that returned a deleted claim or whose question names a deleted entity"},
    "notice_outbox" => {:purged, "notices that mention a deleted claim or entity"},
    "idempotency" => {:purged, "results of requests that mention a deleted claim or entity"},
    "edges" => {:purged, "the dependencies from or to a deleted claim"},
    "disputes" => {:purged, "the disputes about a deleted claim, with their reasons"},
    "gaps" =>
      {:purged,
       "the gaps a search predicted by itself whose question names a deleted entity; the gaps a person declared or reported stay, unlinked, like works, and one whose proposal was a deleted claim is reopened by the use case"},
    "subscriptions" => {:purged, "who followed a deleted claim"},
    "handoffs" => {:purged, "handoffs anchored to a deleted claim or about an entity"},
    "work_items" =>
      {:unlinked, "works lose their link to a deleted claim and keep everything else"},
    "work_claims" =>
      {:unlinked,
       "which work links to which claim, ids only: the trigger of the works removes them as they are unlinked"},
    "work_notes" =>
      {:none, "what a person wrote on a work, as its description: their own text, it stays"},
    "guide_examples" =>
      {:purged, "extraction examples of an area built from the text of a deleted claim"},
    "entities" => {:purged, "the entity and the redirections of the entities merged into it"},
    "entity_links" => {:purged, "what hung on the deleted entities"},
    "entity_names" => {:purged, "the names the deleted entities were called by"},
    "entity_tombstones" => {:tombstone, "the record with no data that the deletion leaves"},
    "entity_types" =>
      {:none, "the types an area declares: the owner's vocabulary, not entity data"},
    "import_jobs" =>
      {:none,
       "the material an import received, not what the network keeps as a claim: it is the importer's and expires on its own"},
    "documents" => {:none, "documents of custody: not touched (SPRINT-023)"},
    "ai_usage_log" => {:none, "cost and tokens of model calls: no text, no claim ids"},
    "ai_budgets" => {:none, "spending limits"},
    "network_status" => {:none, "projection of the state of the network"},
    "access_requests" =>
      {:none,
       "the reason a person wrote to ask for access: what a person declared, not derived from claims or entities; as works, it stays"},
    "access_grants" =>
      {:none, "who was given access to which area, with the reason of the request: no claim text"},
    "event_subscriptions" => {:none, "webhooks of agents: cursor and address, no text"},
    "skills" => {:none, "skills of the library: their own text, not derived from claims"},
    "skill_versions" => {:none, "versions of skills: their own text"},
    "workflows" => {:none, "the workflow of an area: ids and state, no entity data"},
    "workflow_versions" => {:none, "phases of a workflow: the owner's own text"},
    "forms" => {:none, "a form of an area: what its writers typed, state and dates"},
    "form_versions" => {:none, "the fields and texts of a form: the writer's own text"},
    "form_submissions" =>
      {:none,
       "what somebody sent through a form: their own text, not derived from claims or entities; removed with submission-delete, and after 30 days as spam"},
    "form_days" => {:none, "how many a form got each day: numbers"},
    "form_links" =>
      {:none,
       "an open link of a form: the name its owner gave it, dates and counts, no entity data"},
    "network_exports" =>
      {:none,
       "where each export of the network stands; it names the object in the vault with the whole network as it was " <>
         "then, which stays until the export is removed or expires (ADR-157)"},
    "form_link_days" => {:none, "how many an open link got each day: numbers"},
    "cases" =>
      {:none,
       "a case of a workflow: its name is what its starter wrote, as the title of a work, and it keeps ids only of what hangs from it"},
    "workflow_follows" =>
      {:none,
       "who follows which workflow: ids, the area, names of events and phases, and the titles and bodies the person wrote for their own mails"},
    "workflow_mail_log" => {:none, "when a mail went to whom: ids and dates, no text"},
    "workflow_mail" =>
      {:none,
       "what waits to be mailed: names of workflows and cases, titles of works and reasons, as the cases and works themselves keep them; no claim text, and gone in 48 hours"},
    "skill_installs" => {:none, "who installed which skill"},
    "skill_refusals" => {:none, "who said no to the network skill: ids and a number"},
    "onboarding_choices" => {:none, "who read or declined the onboarding guide: ids and dates"},
    "pending_trays" =>
      {:none, "whose tray each one is: ids, key names and permissions, no claim text"},
    "pending_items" =>
      {:none,
       "ids, areas and dates of what waits for a key, a derived copy with no text: the event of the deletion brings it up to date"},
    "pending_changes" => {:none, "the types of the events not yet applied to the trays"},
    "pointer_links" =>
      {:purged,
       "the links of the deleted claims and entities to pointers, with the use note that may carry their text"},
    "pointers" =>
      {:neutralized,
       "a pointer whose destination is deleted keeps its id, area, who and when: name, description, history and health go (DestinationPurger)"},
    "pointer_revisions" =>
      {:neutralized,
       "every instruction of the revisions of those pointers goes, the contact of a person included (DestinationPurger)"}
  }

  @doc "The disposition of every tenant table: `%{table => {:purged | :neutralized | :unlinked | :tombstone | :none, why}}`."
  @spec inventory() :: %{String.t() => {atom(), String.t()}}
  def inventory, do: @inventory

  @impl true
  def purge(tx, %{entities: entities, claims: claims} = request) do
    network = Sql.network(tx)
    ids = entities ++ claims
    pointers = Map.get(request, :pointers, [])

    # what names a pointer that leaves with the entity may carry its name (notices, earlier results)
    mentioned = ids ++ pointers ++ Map.get(request, :revisions, [])
    texts = request |> Map.get(:texts, []) |> Enum.reject(&(&1 in [nil, ""]))
    names = request |> Map.get(:names, []) |> Enum.filter(&(String.length(&1) >= @min_name))

    disputes = disputes_of(network, claims)
    gaps = predicted_gaps(network, names)
    asked = pointer_gaps(network, pointers)

    streams =
      Enum.map(claims, &"claim:#{&1}") ++
        Enum.map(entities, &"entity:#{&1}") ++
        Enum.map(disputes, &"dispute:#{&1}") ++
        Enum.map(pointers, &"pointer:#{&1}") ++ Enum.map(gaps ++ asked, &"gap:#{&1}")

    counts = [
      {"events", neutralize(network, streams)},
      {"disputes", delete_by_ids(network, "disputes", "id", disputes)},
      {"claims", delete_by_ids(network, "claims", "id", claims)},
      {"claim_states", delete_by_ids(network, "claim_states", "id", claims)},
      {"vector_index", delete_indexed(network, "vector_index", claims ++ gaps ++ asked)},
      {"lexical_index", delete_indexed(network, "lexical_index", claims ++ gaps ++ asked)},
      {"question_cache", delete_by_ids(network, "question_cache", "claim", claims)},
      {"answer_verdicts", delete_by_ids(network, "answer_verdicts", "claim", claims)},
      {"claim_fragments", delete_by_ids(network, "claim_fragments", "claim_id", claims)},
      {"gaps", delete_by_ids(network, "gaps", "id", gaps ++ asked)},
      {"usage_log", delete_used(network, claims, names)},
      {"edges", delete_edges(network, claims)},
      {"subscriptions", delete_by_ids(network, "subscriptions", "claim", claims)},
      {"notice_outbox", delete_mentioning(network, "notice_outbox", "data", mentioned)},
      {"idempotency", delete_mentioning(network, "idempotency", "result", mentioned)},
      {"handoffs", delete_mentioning(network, "handoffs", "data", mentioned)},
      {"guide_examples", delete_examples(network, texts)},
      {"work_items", unlink_works(network, claims)},
      {"entity_links", delete_by_ids(network, "entity_links", "entity_id", entities)},
      {"pointer_links", delete_by_ids(network, "pointer_links", "from_id", ids)}
    ]

    %{rows: for({table, n} <- counts, n > 0, into: %{}, do: {table, n}), gaps: gaps}
  end

  # The gaps a search predicted by itself (`searched`, what a question nobody answered leaves) whose question
  # names the entity. What a person declared or reported is theirs, as a work is: it stays.
  defp predicted_gaps(_network, []), do: []

  defp predicted_gaps(network, names) do
    for [id] <-
          Sql.rows(
            """
            SELECT id FROM knowledge.gaps
            WHERE network_id = $1
              AND COALESCE(
                    data->'f'->'origin'->>'$a',
                    CASE WHEN data->'f'->'kind'->>'$a' = 'predicted' THEN 'searched' ELSE 'reported' END
                  ) = 'searched'
              AND #{names_in("data->'f'->>'question'")}
            """,
            [network, names, @min_name]
          ),
        do: id
  end

  # Whether the text, as words, has any of the names (as words) inside it. `$2` holds the names, folded like
  # `Entity.fold/1`; `$3` is `@min_name`. Both sides go through `tejente_words`, which also turns the letters
  # that fold keeps (`ø`, `ß`, `ł`) into plain ones. It can shorten a name or leave nothing of it (`km²`,
  # `ʼʼʼ`), and `%  %` would match every empty text, so the limit is applied again to the folded name.
  defp names_in(text_sql) do
    """
    (' ' || trim(regexp_replace(knowledge.tejente_words(coalesce(#{text_sql}, '')), '\\s+', ' ', 'g')) || ' ')
      LIKE ANY (ARRAY(
        SELECT '% ' || folded.n || ' %'
        FROM (
          SELECT trim(regexp_replace(knowledge.tejente_words(name), '\\s+', ' ', 'g')) AS n
          FROM unnest($2::text[]) AS name
        ) AS folded
        WHERE length(folded.n) >= $3::int))
    """
  end

  # The gaps the health of those pointers opened by itself (ADR-063): their question may say the name.
  defp pointer_gaps(_network, []), do: []

  defp pointer_gaps(network, pointers) do
    for [id] <-
          Sql.rows(
            """
            SELECT id FROM knowledge.gaps
            WHERE network_id = $1
              AND (data->'f'->>'question' LIKE 'How is the data of %'
                   OR data->'f'->>'question' LIKE 'A pointer (%')
              AND EXISTS (SELECT 1 FROM unnest($2::text[]) AS p(id)
                          WHERE strpos(data->'f'->>'question', '(' || p.id || ')') > 0)
            """,
            [network, pointers]
          ),
        do: id
  end

  defp disputes_of(_network, []), do: []

  defp disputes_of(network, claims) do
    for [id] <-
          Sql.rows(
            "SELECT id FROM knowledge.disputes WHERE network_id = $1 AND (claim = ANY($2) OR against = ANY($2))",
            [network, claims]
          ),
        do: id
  end

  defp neutralize(_network, []), do: 0

  defp neutralize(network, streams) do
    Sql.run(
      """
      UPDATE knowledge.events
      SET data = jsonb_set(data, '{"$am","data"}', '{"$am":{"purged":true}}'::jsonb)
      WHERE network_id = $1 AND stream = ANY($2)
      """,
      [network, streams]
    )
  end

  # `table` and `column` are constants of this module, never user input.
  defp delete_by_ids(_network, _table, _column, []), do: 0

  defp delete_by_ids(network, table, column, ids) do
    Sql.run("DELETE FROM knowledge.#{table} WHERE network_id = $1 AND #{column} = ANY($2)", [
      network,
      ids
    ])
  end

  # The index keeps a row per claim and one per phrasing, which point at the claim by `claim_id`.
  defp delete_indexed(_network, _table, []), do: 0

  defp delete_indexed(network, table, claims) do
    Sql.run(
      "DELETE FROM knowledge.#{table} WHERE network_id = $1 AND (claim_id = ANY($2) OR id = ANY($2))",
      [network, claims]
    )
  end

  # The uses that returned a deleted claim, and the questions that named the entity.
  defp delete_used(network, claims, names) do
    returned =
      if claims == [],
        do: 0,
        else:
          Sql.run(
            "DELETE FROM knowledge.usage_log WHERE network_id = $1 AND result_ids && $2::text[]",
            [network, claims]
          )

    asked =
      if names == [],
        do: 0,
        else:
          Sql.run(
            """
            DELETE FROM knowledge.usage_log
            WHERE network_id = $1 AND #{names_in("data->'$am'->>'question'")}
            """,
            [network, names, @min_name]
          )

    returned + asked
  end

  defp delete_edges(_network, []), do: 0

  defp delete_edges(network, claims) do
    Sql.run(
      "DELETE FROM knowledge.edges WHERE network_id = $1 AND (from_node = ANY($2) OR to_node = ANY($2))",
      [network, claims]
    )
  end

  # Rows that carry one of the ids anywhere in their payload (ids are unique, so this is not a fuzzy match).
  defp delete_mentioning(_network, _table, _column, []), do: 0

  defp delete_mentioning(network, table, column, ids) do
    Sql.run(
      """
      DELETE FROM knowledge.#{table}
      WHERE network_id = $1
        AND EXISTS (SELECT 1 FROM unnest($2::text[]) AS wanted(id) WHERE strpos(#{column}::text, wanted.id) > 0)
      """,
      [network, ids]
    )
  end

  defp delete_examples(_network, []), do: 0

  defp delete_examples(network, texts) do
    Sql.run(
      """
      DELETE FROM knowledge.guide_examples
      WHERE network_id = $1
        AND (data->'$am'->>'claim_text' = ANY($2) OR data->'$am'->>'excerpt' = ANY($2))
      """,
      [network, texts]
    )
  end

  # The work stays; only its link to a deleted claim goes (and nothing else is rewritten).
  defp unlink_works(_network, []), do: 0

  defp unlink_works(network, claims) do
    rows =
      Sql.rows(
        """
        SELECT id, data FROM knowledge.work_items
        WHERE network_id = $1
          AND EXISTS (SELECT 1 FROM unnest($2::text[]) AS wanted(id) WHERE strpos(data::text, wanted.id) > 0)
        """,
        [network, claims]
      )

    for [id, data] <- rows, reduce: 0 do
      count ->
        work = Codec.decode(data)
        links = Enum.reject(work.links, &(&1.type == :claim and &1.id in claims))

        if links == work.links do
          count
        else
          Sql.run("UPDATE knowledge.work_items SET data = $3 WHERE network_id = $1 AND id = $2", [
            network,
            id,
            Codec.encode_without(%{work | links: links}, Work.detached_fields())
          ])

          count + 1
        end
    end
  end
end
