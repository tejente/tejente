defmodule Tejente.Knowledge.Shared.Infrastructure.PackageTables do
  @moduledoc """
  What the package of a network does with each tenant table of `knowledge` (NP2 to NP4, ADR-156): it travels,
  is rebuilt or is left out. A new table in `TenantGuard.tables/0`, or a new column in a table that travels,
  fails a test until it is declared here.
  """
  alias Tejente.Shared.NetworkPackage.{Classification, Table}

  @numbered "a number of a sequence of the instance: the lines are written in its order and numbered again"
  @vector "made by the embedding model of this instance: computed again at the destination"

  # what the vault says of each content the package takes: no table holds it for every vault (EX6)
  @files "knowledge.files"

  @doc "The collections of `knowledge` in a package: the tables that travel and what is said of each content."
  @spec collections() :: [String.t()]
  def collections, do: Classification.collections(tables()) ++ [@files]

  @doc "Every tenant table, with the columns of the ones that travel."
  @spec tables() :: [Table.t()]
  def tables, do: content() ++ processes() ++ rebuilt() ++ left_out()

  defp travels(table, reason, columns, options \\ []) do
    {left_out, options} = Keyword.pop(options, :left_out, %{})
    {numbered, options} = Keyword.pop(options, :numbered, true)

    options =
      if numbered,
        do: [left_out: Map.put(left_out, "seq", @numbered), order: ["seq"]] ++ options,
        else: [left_out: left_out] ++ options

    Table.travels("knowledge." <> table, reason, [columns: "network_id " <> columns] ++ options)
  end

  defp content do
    [
      travels("events", "the history of the network", "id type at actor area stream data"),
      travels(
        "claims",
        "claims and their states",
        "id area state valid_until source_location data"
      ),
      travels("claim_states", "what each claim was", "id area recorded_at snapshot"),
      travels("gaps", "questions without an answer", "id area state proposal data",
        redacted: %{"data" => [{["f", "vector"], @vector}]}
      ),
      travels("disputes", "disputes", "id claim against open escalates_at data"),
      travels(
        "subscriptions",
        "subscriptions to claims, areas and queries",
        "id recipient claim area target_key until data",
        left_out: %{"query_vector" => @vector},
        redacted: %{"data" => [{["f", "target", "$am", "vector"], @vector}]}
      ),
      travels("guide_examples", "the examples of an area", "area data"),
      travels("edges", "the graph", "from_node to_node type"),
      travels(
        "documents",
        "documents, their versions and who fetched them",
        "id area status data"
      ),
      travels(
        "document_fragments",
        "the text of the documents in fragments",
        "id document_id version position area text text_hash version_sha256 vector_id page"
      ),
      travels("claim_fragments", "the evidence under the claims", "claim_id fragment_id excerpt",
        numbered: false,
        order: ["claim_id", "fragment_id"]
      ),
      travels("import_jobs", "what was ingested and how it ended", "id status data"),
      travels("skills", "skills", "id area name data kind"),
      travels("skill_versions", "the versions of the skills", "id skill_id area state data"),
      travels("pointers", "pointers and their health", "id area state destination data health
        last_verified_at verified_by broken_reason broken_at health_episode"),
      travels("pointer_revisions", "changes of pointers", "id pointer_id area state data"),
      travels(
        "pointer_links",
        "what a pointer hangs from",
        "pointer_id from_type from_id use_note"
      ),
      travels("entities", "entities", "id area type external_id data",
        redacted: %{
          "data" => [
            {["f", "webhook_url"],
             "kept for an earlier release, which nothing reads: an address that may carry a token"}
          ]
        }
      ),
      travels("entity_types", "the types of entity of an area", "area key data"),
      travels("entity_links", "what an entity is linked to", "entity_id type target_id"),
      travels("entity_names", "the names an entity is found by", "entity_id key",
        numbered: false,
        order: ["entity_id", "key"]
      ),
      travels("entity_tombstones", "what is left of a merged or deleted entity", "id area data")
    ]
  end

  defp processes do
    [
      travels("handoffs", "handoffs", "id data sender recipient expires_at"),
      travels(
        "work_items",
        "works",
        "id area state data case_id phase visit role expected_time expected_at late_at system",
        left_out: %{"claims_linked" => "marks the rows of work_claims, which is rebuilt"},
        redacted: %{
          "data" => [{["f", "claim"], "the lease a key of this instance holds on the work"}]
        }
      ),
      travels(
        "work_notes",
        "the notes of the works",
        "id work_id n author agent text at removed_by removed_at",
        numbered: false,
        order: ["work_id", "n"]
      ),
      travels(
        "work_dependencies",
        "what each work waits for",
        "id work_id depends_on added_by added_at removed_by removed_at freed_by stuck_told_at
         owes_free added_reason removed_reason told_to"
      ),
      travels(
        "onboarding_choices",
        "who read or declined the onboarding",
        "actor read_at declined_at",
        numbered: false,
        order: ["actor"]
      ),
      travels("access_requests", "requests of access", "id area requester state data"),
      travels("access_grants", "access grants", "id beneficiary state data"),
      travels("workflows", "workflows", "id area state data"),
      travels(
        "workflow_versions",
        "the versions of the workflows, with what each tells the external systems",
        "id workflow_id number area state data notifies systems"
      ),
      travels("cases", "cases", "id area workflow_id state data"),
      travels(
        "workflow_follows",
        "the follows of workflows by mail: events, phases, own title and body",
        "id recipient workflow_id area data"
      ),
      travels(
        "external_systems",
        "the external systems, without what signs their messages",
        "id name disabled confirmed_areas created_by created_at",
        carried_as: %{
          "confirmed_sealed" =>
            {"address",
             "sealed with a key of this instance: the address travels readable, the signing secret not"}
        },
        left_out: %{
          "draft_sealed" => "a change nobody confirmed, with its signing secret",
          "draft_areas" => "of the change nobody confirmed",
          "draft_pin_at" => "a pin of this instance",
          "last_test_result" => "a test made from this instance",
          "last_test_status" => "a test made from this instance",
          "last_test_at" => "a test made from this instance",
          "tests" => "the limit of tests of this instance",
          "waits_confirmation" => "that it came in with an import and is not confirmed here"
        }
      ),
      travels("forms", "forms", "id area state data"),
      travels("form_versions", "the versions of the forms", "form_id number data",
        numbered: false,
        order: ["form_id", "number"]
      ),
      travels(
        "form_submissions",
        "what was sent through the forms",
        "id form_id area state origin submitted_at marked_at data content case_id case_code link_id"
      )
    ]
  end

  defp rebuilt do
    Enum.map(
      [
        {"vector_index", "the vector index, of the embedding model of the instance"},
        {"lexical_index", "the word index"},
        {"lexical_words", "the table of words of the word index"},
        {"lexical_words_pending", "what the table of words has still to read"},
        {"question_cache", "the questions made for each claim"},
        {"answer_verdicts", "a cache of what the judge said of a question and a claim"},
        {"pending_trays", "the tray of each key"},
        {"pending_items", "the items of the trays"},
        {"pending_changes", "what the trays have still to read"},
        {"storage_ledger", "the bytes the network takes in the storage of the instance"},
        {"work_claims", "an index of the claims each work links to"},
        {"network_status", "a copy of the status the networks context keeps"}
      ],
      fn {table, reason} -> Table.rebuilt("knowledge." <> table, reason) end
    )
  end

  defp left_out do
    Enum.map(
      [
        {"idempotency", "the requests already answered"},
        {"usage_log", "the log of the questions asked"},
        {"ai_usage_log", "the use of AI and what it cost this instance"},
        {"ai_budgets", "a budget of this instance"},
        {"notice_outbox", "notices still to be delivered by this instance"},
        {"event_subscriptions",
         "the webhooks agents subscribed with their keys, which end with the key (ADR-124)"},
        {"skill_installs", "the installs of a skill on the keys of this instance"},
        {"skill_refusals", "what a key of this instance refused"},
        {"vault_files", "the records of the vault of this instance, with wrapped keys"},
        {"vault_deletions", "objects this instance has to remove"},
        {"vault_uploads", "uploads in progress"},
        {"vault_parts", "the parts of uploads in progress"},
        {"vault_shredded", "what this vault destroyed"},
        {"upload_claims", "leases of uploads"},
        {"network_exports",
         "the exports of this network made on this instance, each naming the object in the vault that holds its package"},
        {"secrets", "one-time secrets"},
        {"secret_pins", "the pins of one-time secrets"},
        {"secret_audit", "the audit of one-time secrets"},
        {"secret_requests", "the requests of one-time secrets"},
        {"workflow_mail", "the queue of the mail of follows"},
        {"workflow_mail_log", "the log of the mail of follows"},
        {"external_system_pins", "the pins of external systems"},
        {"external_system_history", "the history of external systems on this instance"},
        {"external_deliveries", "the messages to external systems and their state"},
        {"external_delivery_numbers", "the numbering of those messages"},
        {"form_days", "the counters of each day of a form"},
        {"form_links", "open links of forms: whoever holds one writes in this instance"},
        {"form_link_days", "the counters of each day of an open link"}
      ],
      fn {table, reason} -> Table.left_out("knowledge." <> table, reason) end
    )
  end
end
