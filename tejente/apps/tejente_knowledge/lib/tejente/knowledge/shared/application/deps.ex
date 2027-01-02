defmodule Tejente.Knowledge.Shared.Application.Deps do
  @moduledoc """
  The ports a use case runs with: one adapter module per port,
  the network's `scope` and the configuration. Use cases call
  `d.claims.get(d.scope, id)`; the composition root (or a test) builds it.
  """
  alias Tejente.Knowledge.Shared.Domain.Scope

  @default_config %{
    # Similarity above which a proposal is flagged as a possible duplicate (0–1).
    duplicate_threshold: 0.9,
    # Similarity above which a dry run lists a claim as alike, to change it instead (ADR-042).
    similar_threshold: 0.75,
    # Retries when the set of areas touched by a cascade changes while locking.
    max_lock_retries: 3,
    # Maximum depth of a suspicion cascade.
    max_cascade_depth: 20,
    # Meaning similarity an active result needs for a query to count as answered (0–1).
    answer_threshold: 0.5,
    # Meaning similarity a candidate needs to be a weak answer: something found, not an answer (0–1).
    weak_threshold: 0.35,
    # The same question asked at least this many times (or by two actors) becomes a predicted gap.
    gap_min_repeats: 2,
    # Similarity two questions in different languages need to be the same question (0–1).
    same_question_similarity: 0.9,
    # Reciprocal rank fusion constant: each result adds 1 / (rrf_k + rank) per list.
    rrf_k: 60,
    # How long before expiry the owner is warned (ISO 8601 duration, ADR-010).
    expiry_warning: "P14D",
    # Days without a verification before a pointer is stale (ADR-063); a network may fix its own.
    pointer_freshness_days: 365,
    # Days the owner has to answer about a broken or stale pointer before it opens a gap (ADR-063).
    pointer_unanswered_days: 3,
    # Similarity a pointer needs to be suggested to a claim being proposed (0-1, ADR-064); a network may fix it.
    pointer_suggestion_threshold: 0.75,
    # Similarity a new claim needs with a subscribed query to trigger a notice (ADR-012).
    subscription_similarity: 0.8,
    # Imported claims at least this similar to an active claim become a change of it (ADR-015).
    update_threshold: 0.75,
    # Most imported proposals per review batch.
    import_batch_size: 50,
    # Similarity a claim needs to be a candidate the answer judge looks at (0–1, GP10).
    candidate_threshold: 0.5,
    # Reserved for the candidate selection: how far the closest candidate must lead the next one.
    candidate_margin: 0.05,
    # Probability the judge must give for a claim to count as the answer to a question (0–1, GP7).
    judge_threshold: 0.8,
    # Model the verdict cache is keyed by when the judge adapter does not name its own (GP11).
    judge_model: "liquid/d1.3",
    # Maximum characters per segment sent to the model.
    segment_chars: 4000,
    # Failed runs before an import job is marked failed.
    max_import_attempts: 3,
    # Similarity above which a reported question joins an existing gap (0–1).
    gap_similarity: 0.85,
    # Similarity to the nearest claim needed to assign a gap to that claim's area (0–1).
    area_confidence: 0.5,
    # Phrasings generated per claim, indexed as retrieval aliases when it is published (ADR-039).
    claim_questions: 3,
    # Whether the alias indexer runs at all: the emergency switch of ADR-039.
    index_aliases: true,
    # Claims the alias sweep takes per tick: one LLM call each, and a tick times out at 120 s.
    alias_batch: 25,
    # Index the source excerpt as a lexical alias: the document's own vocabulary.
    alias_excerpt: true,
    # Where the phrasings are generated in ingest: :auto (one segment inline), :always, :never.
    questions_inline: :auto,
    # Whether ingest matches the phrasings against open and predicted gaps (ADR-039).
    gap_crosscheck: true,
    # Whether an ingested document keeps its literal text as searchable evidence (request 13).
    evidence_index: true,
    # Whether a search nobody can answer registers a predicted gap by itself (request 16).
    auto_gaps: true,
    # Who suggests the links between the claims of an ingest (IN13, IN17): :off, :document (the
    # claims of one segment) or :network (those, and the active claims the importer can see).
    suggest_links: :network,
    # Confidence a suggested link needs to be kept (0-1).
    link_threshold: 0.7,
    # Most suggested links that leave one claim.
    max_links_per_claim: 3,
    # WF44: the mails of workflow subscriptions one run sends to a network, the events of one mail, and the
    # seconds after which a run starts no other one (the scheduler gives a network 120)
    follow_mails_per_run: 50,
    # WF51: mails a person gets in an hour before what waits comes grouped in one
    follow_mails_per_hour: 30,
    follow_items_per_mail: 100,
    follow_send_seconds: 60,
    # HO7: handoffs and replies one actor may write per hour (TEJENTE_HANDOFF_LIMIT_PER_HOUR).
    handoff_per_hour: 30,
    # PN15: a tray whose changes wait longer than this (seconds) is not served: `pending` reads the tables.
    pending_max_lag_s: 30,
    # PN17: how often (seconds) each tray is compared with what rebuilding it would give.
    pending_verify_after_s: 3600,
    # custody (CU10, ADR-091): what an area keeps unless it says otherwise, and what none goes above;
    # `TEJENTE_CUSTODY_DEFAULT_MB` and `TEJENTE_CUSTODY_MAX_MB`, in bytes
    custody_default_bytes: 25_000_000,
    custody_max_bytes: 25_000_000,
    # ADR-092: the part size (`TEJENTE_CUSTODY_CHUNK_MB`), how many large transfers run at once
    # (`TEJENTE_CUSTODY_CONCURRENT_TRANSFERS`), how long staged parts live (`TEJENTE_CHUNKED_LINK_SECONDS`)
    # and the largest stored file `ingest` reads into memory
    custody_chunk_bytes: 25_000_000,
    custody_concurrent_transfers: 2,
    custody_stage_seconds: 7200,
    # CU31: how long the claim of a completion lasts without being renewed, so how long a server that died
    # blocks its upload
    custody_claim_seconds: 60,
    ingest_max_bytes: 25_000_000,
    # ADR-099: the most pages of a file `ingest` reads (`TEJENTE_INGEST_MAX_PAGES`)
    ingest_max_pages: 100,
    # EN38, ADR-163: whether `entity search` warns of the works in progress about the name
    # (`TEJENTE_ENTITY_WORK_NOTICE`)
    entity_work_notice: false
  }

  @enforce_keys [:scope]
  # one field per port: a flat struct of them is the point
  # credo:disable-for-next-line Credo.Check.Warning.StructFieldAmount
  defstruct [
    :scope,
    :uow,
    # groups the reads of one operation in one transaction (PF38)
    :reads,
    :events,
    :claims,
    :gaps,
    :disputes,
    :areas,
    # `fn area_id -> boolean`: whether the area takes writes as the network stands now, not as this request
    # loaded it (FM76). Without it, `areas` says.
    :area_open_now,
    :graph,
    :embedder,
    :vectors,
    :lexical,
    :vault,
    :access,
    :notifier,
    :clock,
    :ids,
    :idempotency,
    :upload_claims,
    :storage,
    :forbidden,
    :guides,
    :usage,
    :ai_usage,
    :outbox,
    :subscriptions,
    :follows,
    :follow_mailer,
    :llm,
    :judge,
    :verdicts,
    :questions,
    :reader,
    :fetcher,
    :imports,
    :documents,
    :fragments,
    :work,
    :work_notes,
    :dependencies,
    :skills,
    :onboarding,
    :pointers,
    :workflows,
    :cases,
    :forms,
    :case_opener,
    :closing,
    :entities,
    :purge,
    :destinations,
    :handoffs,
    :access_requests,
    :secrets,
    :secret_requests,
    :secret_cipher,
    :external_systems,
    :deliveries,
    :notice_edge,
    :phase_signer,
    :webhooks,
    :administrators,
    :network_status,
    :network_data,
    # the export of a whole network (ADR-157)
    :exports,
    :package_rows,
    :network_source,
    :export_notifier,
    # true when nothing here prepares an export (ADR-157)
    :exports_off,
    # sealing a package with a password (ADR-160)
    :package_seal,
    # the import of a whole network (ADR-158)
    :import_data,
    :trays,
    # set only on deps a round of the scheduler shared (PF13): loads them again
    :current,
    config: @default_config
  ]

  @type t :: %__MODULE__{scope: Scope.t()}

  @doc """
  Runs `fun`, which only reads, with its reads sharing one transaction (PF38, ADR-149): no write, no unit of
  work and no call outside the server inside it. Deps with no read group run it as it is.
  """
  @spec reading(t(), (-> result)) :: result when result: term()
  def reading(%__MODULE__{reads: nil}, fun), do: fun.()
  def reading(%__MODULE__{reads: reads, scope: scope}, fun), do: reads.run(scope, fun)

  @doc """
  PF13, the one rule of a process of the scheduler: what a round shared may say whether there is something to do,
  and nothing is written, told or dropped with it. `find` only reads; when the deps are shared and it finds
  `something?`, the configuration of now is loaded and `find` runs again with it. Answers the deps and what was
  found, the ones to act with. Called with no transaction open and no lock held: it loads.
  """
  @spec deciding(t(), (t() -> found), (found -> boolean())) :: {t(), found} when found: var
  def deciding(%__MODULE__{} = d, find, something? \\ &(&1 != [])) do
    found = find.(d)

    if d.current && something?.(found) do
      d = current(d)
      {d, find.(d)}
    else
      {d, found}
    end
  end

  @doc "The deps with the configuration as it is now (PF13): `d` itself unless a round of the scheduler shared it."
  @spec current(t()) :: t()
  def current(%__MODULE__{current: nil} = d), do: d
  def current(%__MODULE__{current: load}), do: load.()

  @doc """
  Starting values; tune them with real use. The runtime may override
  any of them with `config :tejente_knowledge, :overrides, %{...}` — a keyword list is accepted too,
  which is what `config/3` builds (ADR-039).
  """
  @spec default_config() :: map()
  def default_config do
    overrides =
      :tejente_knowledge
      |> Application.get_env(:overrides, %{})
      |> Map.new()

    Map.merge(@default_config, overrides)
  end
end
