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
  use Tejente.Knowledge.Test.Contracts.ImpactReadsContract
  use Tejente.Knowledge.Test.Contracts.PathReadsContract
  use Tejente.Knowledge.Test.Contracts.AreaReadsContract
  use Tejente.Knowledge.Test.Contracts.WorkCountContract
  use Tejente.Knowledge.Test.Contracts.TrayStoreContract
  use Tejente.Knowledge.Test.Contracts.WorkStoreContract
  use Tejente.Knowledge.Test.Contracts.HandoffStoreContract
  use Tejente.Knowledge.Test.Contracts.AccessStoreContract
  use Tejente.Knowledge.Test.Contracts.DocumentStoreContract

  alias Tejente.Knowledge.Test.Contracts.Helpers
  alias Tejente.Knowledge.Test.InMemory.Clock
  alias Tejente.Knowledge.Test.Postgres

  @moduletag :postgres

  setup_all do: Postgres.real_connections()

  defp adapters do
    w = Tejente.Knowledge.Test.Fixture.setup(areas: [], actors: [])
    %{d: struct!(w.d, Postgres.empty_stores()), advance_days: &Clock.advance_days(w.env, &1)}
  end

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
end
