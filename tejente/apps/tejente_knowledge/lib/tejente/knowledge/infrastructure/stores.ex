defmodule Tejente.Knowledge.Infrastructure.Stores do
  @moduledoc """
  The persistence adapters of the core on Ecto, keyed by `Deps` field. The
  composition root builds a network's `Deps` from these plus the adapters that
  are not persistence (LLM, embedder, vault, notifier, reader, fetcher, access
  control: C1/C2).
  """

  @spec postgres() :: %{atom() => module()}
  def postgres do
    %{
      uow: Tejente.Knowledge.Shared.Infrastructure.EctoUnitOfWork,
      reads: Tejente.Knowledge.Shared.Infrastructure.EctoReadGroup,
      events: Tejente.Knowledge.Shared.Infrastructure.EctoEventStore,
      idempotency: Tejente.Knowledge.Shared.Infrastructure.EctoIdempotencyStore,
      upload_claims: Tejente.Knowledge.Shared.Infrastructure.EctoUploadClaims,
      storage: Tejente.Knowledge.Shared.Infrastructure.EctoStorageLedger,
      outbox: Tejente.Knowledge.Shared.Infrastructure.EctoNoticeOutbox,
      claims: Tejente.Knowledge.Claims.Infrastructure.EctoClaimStore,
      gaps: Tejente.Knowledge.Gaps.Infrastructure.EctoGapStore,
      disputes: Tejente.Knowledge.Disputes.Infrastructure.EctoDisputeStore,
      subscriptions: Tejente.Knowledge.Subscriptions.Infrastructure.EctoSubscriptionStore,
      follows: Tejente.Knowledge.Follows.Infrastructure.EctoFollowStore,
      imports: Tejente.Knowledge.Ingest.Infrastructure.EctoImportJobStore,
      documents: Tejente.Knowledge.Documents.Infrastructure.EctoDocumentStore,
      fragments: Tejente.Knowledge.Documents.Infrastructure.EctoFragmentStore,
      work: Tejente.Knowledge.Work.Infrastructure.EctoWorkStore,
      work_notes: Tejente.Knowledge.Work.Infrastructure.EctoWorkNoteStore,
      dependencies: Tejente.Knowledge.Work.Infrastructure.EctoDependencyStore,
      skills: Tejente.Knowledge.Skills.Infrastructure.EctoSkillStore,
      onboarding: Tejente.Knowledge.Onboarding.Infrastructure.EctoOnboardingStore,
      pointers: Tejente.Knowledge.Pointers.Infrastructure.EctoPointerStore,
      workflows: Tejente.Knowledge.Workflows.Infrastructure.EctoWorkflowStore,
      cases: Tejente.Knowledge.Cases.Infrastructure.EctoCaseStore,
      forms: Tejente.Knowledge.Forms.Infrastructure.EctoFormStore,
      closing: Tejente.Knowledge.Cases.Application.Closing,
      case_opener: Tejente.Knowledge.Cases.Application.FromForm,
      entities: Tejente.Knowledge.Entities.Infrastructure.EctoEntityStore,
      purge: Tejente.Knowledge.Entities.Infrastructure.EctoEntityPurge,
      destinations: Tejente.Knowledge.Pointers.Application.DestinationPurge,
      handoffs: Tejente.Knowledge.Handoffs.Infrastructure.EctoHandoffStore,
      access_requests: Tejente.Knowledge.AccessRequests.Infrastructure.EctoAccessStore,
      secrets: Tejente.Knowledge.Secrets.Infrastructure.EctoSecretStore,
      secret_requests: Tejente.Knowledge.Secrets.Infrastructure.EctoSecretRequestStore,
      external_systems: Tejente.Knowledge.ExternalSystems.Infrastructure.EctoSystemStore,
      deliveries: Tejente.Knowledge.ExternalSystems.Infrastructure.EctoDeliveryStore,
      phase_signer: Tejente.Knowledge.ExternalSystems.Infrastructure.PhaseSigner,
      trays: Tejente.Knowledge.Pending.Infrastructure.EctoTrayStore,
      guides: Tejente.Knowledge.Shared.Infrastructure.EctoAreaGuideStore,
      usage: Tejente.Knowledge.Shared.Infrastructure.EctoUsageLog,
      ai_usage: Tejente.Knowledge.Shared.Infrastructure.EctoAiUsageLog,
      questions: Tejente.Knowledge.Shared.Infrastructure.EctoQuestionCache,
      verdicts: Tejente.Knowledge.Shared.Infrastructure.EctoAnswerVerdicts,
      graph: Tejente.Knowledge.Graph.Infrastructure.EctoDependencyGraph,
      vectors: Tejente.Knowledge.Search.Infrastructure.EctoVectorIndex,
      lexical: Tejente.Knowledge.Search.Infrastructure.EctoLexicalIndex,
      network_status: Tejente.Knowledge.Shared.Infrastructure.EctoNetworkStatus,
      network_data: Tejente.Knowledge.Shared.Infrastructure.EctoNetworkData,
      exports: Tejente.Knowledge.Exports.Infrastructure.EctoExportStore,
      import_data: Tejente.Knowledge.Imports.Infrastructure.EctoImportData,
      package_rows: Tejente.Knowledge.Exports.Infrastructure.EctoPackageRows,
      clock: Tejente.Knowledge.Shared.Infrastructure.SystemClock
    }
  end
end
