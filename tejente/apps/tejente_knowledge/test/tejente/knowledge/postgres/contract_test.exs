defmodule Tejente.Knowledge.Postgres.ContractTest do
  # The store contract suite and the scenarios on the Ecto adapters;
  # the in-memory twin is `contract_test.exs`.
  use ExUnit.Case, async: false
  use Tejente.Knowledge.Test.Contracts.PersistenceContract
  use Tejente.Knowledge.Test.Contracts.ClaimGapDisputeContract
  use Tejente.Knowledge.Test.Contracts.OtherStoresContract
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
  use Tejente.Knowledge.Test.Contracts.WorkStoreContract
  use Tejente.Knowledge.Test.Contracts.WorkNoteStoreContract
  use Tejente.Knowledge.Test.Contracts.DependencyStoreContract
  use Tejente.Knowledge.Test.Contracts.HandoffStoreContract
  use Tejente.Knowledge.Test.Contracts.ExternalSystemStoreContract
  use Tejente.Knowledge.Test.Contracts.DeliveryStoreContract
  use Tejente.Knowledge.Test.Contracts.AccessStoreContract
  use Tejente.Knowledge.Test.Contracts.DocumentStoreContract
  use Tejente.Knowledge.Test.Contracts.AccessControlContract
  use Tejente.Knowledge.Test.Contracts.SkillStoreContract
  use Tejente.Knowledge.Test.Contracts.OnboardingStoreContract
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

  import Tejente.Knowledge.Test.Contracts.Helpers,
    only: [access_request: 2, access_request: 1, write: 2]

  alias Tejente.Knowledge.Shared.Infrastructure.Repo
  alias Tejente.Knowledge.Test.Contracts.Helpers
  alias Tejente.Knowledge.Test.InMemory.Clock
  alias Tejente.Knowledge.Test.Postgres

  @moduletag :postgres

  setup_all do: Postgres.real_connections()

  defp adapters do
    w = Tejente.Knowledge.Test.Fixture.setup(areas: [], actors: [])
    %{d: struct!(w.d, Postgres.empty_stores()), advance_days: &Clock.advance_days(w.env, &1)}
  end

  # the access control and the area registry of the Ecto side are read from the configuration, not a table
  defp access_world, do: Tejente.Knowledge.Test.Contracts.AccessWorld.config()

  defp scenario_stores, do: Postgres.empty_stores()

  test "MG12 counts the same links between sub-areas in one pass as claim by claim" do
    a = adapters()

    Helpers.save_claims(a, [
      Helpers.claim("a", area: "roofs"),
      Helpers.claim("b", area: "facades", visibility: "role:partner"),
      Helpers.claim("c", area: "projects")
    ])

    Helpers.add_edges(a, [
      Helpers.dep("a", "b"),
      Helpers.dep("b", "c"),
      Helpers.dep("b", "c", :uses),
      Helpers.dep("c", "a"),
      Helpers.dep("project:x", "a")
    ])

    rows = fn -> a.d.graph.group_link_counts(a.d.scope, ["roofs", "facades"], :area) end
    followed = rows.()
    Application.put_env(:tejente_knowledge, :follow_links_up_to, 0)
    on_exit(fn -> Application.delete_env(:tejente_knowledge, :follow_links_up_to) end)

    assert rows.() == followed
    assert Enum.sum_by(followed, & &1.count) == 4
  end

  # `save` takes at least one phrasing, so such a row is written by hand
  test "PF28 gives nothing for a cached entry with no phrasing" do
    a = adapters()
    :ok = a.d.questions.save(a.d.scope, "claim_1", 1, ["one?"])
    Repo.query!("UPDATE knowledge.question_cache SET questions = '[]'::jsonb")

    assert a.d.questions.get_many(a.d.scope, [{"claim_1", 1}]) == %{}
  end

  # the double lets a person hold several open requests (see `InMemory.AccessStore`): only the table refuses
  test "CT2 refuses a second open request of the same person for the same area, and discards the transaction" do
    a = adapters()
    write(a, &(:ok = a.d.access_requests.save_request(&1, access_request("r1"))))

    assert_raise_any = fn fun ->
      try do
        fun.()
        :saved
      rescue
        _ -> :refused
      end
    end

    assert assert_raise_any.(fn ->
             write(a, fn tx ->
               :ok =
                 a.d.access_requests.save_request(
                   tx,
                   access_request("r0", requester: "rosa")
                 )

               :ok = a.d.access_requests.save_request(tx, access_request("r2"))
             end)
           end) == :refused

    assert a.d.access_requests.list_requests(a.d.scope, %{}) |> Helpers.ids() == ~w(r1)

    # another person, another area, or one that is no longer open are not a second open request
    write(a, fn tx ->
      :ok = a.d.access_requests.save_request(tx, access_request("r3", requester: "rosa"))
      :ok = a.d.access_requests.save_request(tx, access_request("r4", area: "projects"))
      :ok = a.d.access_requests.save_request(tx, access_request("r5", state: :approved))
      :ok = a.d.access_requests.save_request(tx, access_request("r1", state: :approved))
      :ok = a.d.access_requests.save_request(tx, access_request("r6"))
    end)

    assert a.d.access_requests.list_requests(a.d.scope, %{states: [:pending]}) |> Helpers.ids() ==
             ~w(r3 r4 r6)
  end
end
