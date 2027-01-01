defmodule Tejente.Knowledge.Test.Contracts do
  @moduledoc """
  Contract tests: the behaviour every adapter of a
  port must have. `use Tejente.Knowledge.Test.Contracts` in a test module that defines

    * `adapters/0` — `%{d: %Deps{}, advance_days: (n -> any)}` over an empty
      store of a world with no areas or actors;
    * `scenario_stores/0` — store adapters to put over the in-memory ones in the
      scenarios (`%{}` keeps the in-memory ones).

  The in-memory adapters run it in A3 (`contract_test.exs`); the Ecto ones in B2.
  Every test description is prefixed by its R-id.
  """

  defmacro __using__(_opts) do
    quote do
      use Tejente.Knowledge.Test.Contracts.PersistenceContract
      use Tejente.Knowledge.Test.Contracts.ReadGroupContract
      use Tejente.Knowledge.Test.Contracts.UploadClaimsContract
      use Tejente.Knowledge.Test.Contracts.StorageLedgerContract
      use Tejente.Knowledge.Test.Contracts.ClaimGapDisputeContract
      use Tejente.Knowledge.Test.Contracts.OtherStoresContract
      use Tejente.Knowledge.Test.Contracts.UndoStoresContract
      use Tejente.Knowledge.Test.Contracts.QuestionGraphVectorContract
      use Tejente.Knowledge.Test.Contracts.LexicalIndexContract
      use Tejente.Knowledge.Test.Contracts.ScenariosContract
      use Tejente.Knowledge.Test.Contracts.WebReadsContract
      use Tejente.Knowledge.Test.Contracts.AreaCountsContract
      use Tejente.Knowledge.Test.Contracts.PathReadsContract
      use Tejente.Knowledge.Test.Contracts.AreaReadsContract
      use Tejente.Knowledge.Test.Contracts.ReviewReadsContract
      use Tejente.Knowledge.Test.Contracts.WorkCountContract
      use Tejente.Knowledge.Test.Contracts.TrayStoreContract
      use Tejente.Knowledge.Test.Contracts.ClaimExpiryContract
      use Tejente.Knowledge.Test.Contracts.ClaimRowsContract
      use Tejente.Knowledge.Test.Contracts.ListRowsContract
      use Tejente.Knowledge.Test.Contracts.WorkStoreContract
      use Tejente.Knowledge.Test.Contracts.WorkNoteStoreContract
      use Tejente.Knowledge.Test.Contracts.DependencyStoreContract
      use Tejente.Knowledge.Test.Contracts.HandoffStoreContract
      use Tejente.Knowledge.Test.Contracts.SecretStoreContract
      use Tejente.Knowledge.Test.Contracts.SecretRequestStoreContract
      use Tejente.Knowledge.Test.Contracts.ExternalSystemStoreContract
      use Tejente.Knowledge.Test.Contracts.DeliveryStoreContract
      use Tejente.Knowledge.Test.Contracts.AccessStoreContract
      use Tejente.Knowledge.Test.Contracts.DocumentStoreContract
      use Tejente.Knowledge.Test.Contracts.AccessControlContract
      use Tejente.Knowledge.Test.Contracts.SkillStoreContract
      use Tejente.Knowledge.Test.Contracts.OnboardingStoreContract
      use Tejente.Knowledge.Test.Contracts.ExportStoreContract
      use Tejente.Knowledge.Test.Contracts.PointerStoreContract
      use Tejente.Knowledge.Test.Contracts.WorkflowStoreContract
      use Tejente.Knowledge.Test.Contracts.CaseStoreContract
      use Tejente.Knowledge.Test.Contracts.FormStoreContract
      use Tejente.Knowledge.Test.Contracts.FragmentStoreContract
      use Tejente.Knowledge.Test.Contracts.EntityStoreContract
      use Tejente.Knowledge.Test.Contracts.SubscriptionStoreContract
      use Tejente.Knowledge.Test.Contracts.FollowStoreContract
      use Tejente.Knowledge.Test.Contracts.AnswerVerdictsContract
      use Tejente.Knowledge.Test.Contracts.AiUsageContract
      use Tejente.Knowledge.Test.Contracts.NetworkStatusContract
      use Tejente.Knowledge.Test.Contracts.EventStoreContract
      use Tejente.Knowledge.Test.Contracts.UsageLogContract
      use Tejente.Knowledge.Test.Contracts.VectorIndexContract
      use Tejente.Knowledge.Test.Contracts.NetworkDataContract
      use Tejente.Knowledge.Test.Contracts.EntityPurgeContract
      use Tejente.Knowledge.Test.Contracts.CatchUpContract
    end
  end
end
