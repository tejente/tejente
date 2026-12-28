defmodule Tejente.Knowledge.Test.InMemory do
  @moduledoc "Builds the deps of a test world."
  alias Tejente.Knowledge.Shared.Application.Deps
  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Test.InMemory, as: M

  @doc "Deps on the in-memory adapters for `network` of the world `env`."
  def deps(env, network, config \\ %{}) do
    %Deps{
      scope: Scope.new(network, env),
      uow: M.UnitOfWork,
      events: M.EventStore,
      claims: M.ClaimStore,
      gaps: M.GapStore,
      disputes: M.DisputeStore,
      areas: M.AreaRegistry,
      graph: M.Graph,
      embedder: M.HashingEmbedder,
      vectors: M.VectorIndex,
      lexical: M.LexicalIndex,
      vault: M.Vault,
      upload_claims: M.UploadClaims,
      storage: M.StorageLedger,
      access: M.AccessControl,
      notifier: M.Notifier,
      clock: M.Clock,
      ids: M.Ids,
      idempotency: M.Idempotency,
      forbidden: M.PatternDetector,
      guides: M.Guides,
      usage: M.UsageLog,
      ai_usage: M.AiUsage,
      outbox: M.Outbox,
      subscriptions: M.SubscriptionStore,
      follows: M.FollowStore,
      follow_mailer: M.FollowMailer,
      llm: M.ScriptedLlm,
      judge: M.ScriptedJudge,
      questions: M.QuestionCache,
      verdicts: M.AnswerVerdicts,
      reader: M.PlainTextReader,
      fetcher: M.Fetcher,
      imports: M.ImportJobStore,
      documents: M.DocumentStore,
      fragments: M.FragmentStore,
      work: M.WorkStore,
      work_notes: M.WorkNoteStore,
      dependencies: M.DependencyStore,
      skills: M.SkillStore,
      onboarding: M.OnboardingStore,
      pointers: M.PointerStore,
      workflows: M.WorkflowStore,
      cases: M.CaseStore,
      closing: Tejente.Knowledge.Cases.Application.Closing,
      entities: M.EntityStore,
      purge: M.EntityPurge,
      destinations: Tejente.Knowledge.Pointers.Application.DestinationPurge,
      handoffs: M.HandoffStore,
      secrets: M.SecretStore,
      secret_requests: M.SecretRequestStore,
      secret_cipher: M.SecretCipher,
      access_requests: M.AccessStore,
      network_status: M.NetworkStatus,
      network_data: M.NetworkData,
      config: Map.merge(Deps.default_config(), config)
    }
  end
end
