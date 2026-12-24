defmodule TejenteWeb.BootTest do
  # The scheduler lists networks through the status projection, so a network without a row is
  # invisible to every periodic process (ADR-031, TN5). The boot seeds it.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Infrastructure.Stores
  alias Tejente.Knowledge.Shared.Infrastructure.{EctoNetworkStatus, Repo, TenantGuard}
  alias Tejente.Networks.Networks.Application.DeleteNetwork
  alias Tejente.Shared.Actor
  alias TejenteWeb.{Boot, Test.McpHelpers}

  test "seeds the status projection of the networks created before the subscriber" do
    id = McpHelpers.create_network("reconcile")

    # Components are not consumed in tests, so the projection has no row, as in the instance
    # whose networks predate the subscriber.
    assert status_rows(id) == 0
    assert :ok = Boot.ensure_network_status!()
    assert status_rows(id) == 1

    assert Tejente.Knowledge.Shared.Infrastructure.EctoNetworkStatus.status(Scope.new(id)) ==
             :active
  end

  test "does not bring a deleted network back" do
    id = McpHelpers.create_network("gone")
    deps = Tejente.Knowledge.Shared.Infrastructure.NetworkStatusSubscriber.deps(id)

    :ok =
      Tejente.Knowledge.Shared.Application.RecordNetworkStatus.run(deps, :deleted)

    assert :ok = Boot.ensure_network_status!()

    assert Tejente.Knowledge.Shared.Infrastructure.EctoNetworkStatus.status(Scope.new(id)) ==
             :deleted
  end

  test "TN13 removes what is left of the deleted networks, and nothing of the others" do
    names = ~w(left alive resting unheard listed)

    networks =
      for name <- names, into: %{} do
        id = McpHelpers.create_network(name)
        # what a write that crossed the delete left, before the writes were refused
        fill(id)
        {name, id}
      end

    record = fn name, status ->
      :ok = EctoNetworkStatus.record(Scope.new(networks[name]), status)
    end

    {:ok, _} = DeleteNetwork.run(%{actor: Actor.system(), id: networks["left"]})
    record.("left", :deleted)
    record.("alive", :active)
    record.("resting", :suspended)
    # deleted for `networks` and not yet here: its event is still to come
    {:ok, _} = DeleteNetwork.run(%{actor: Actor.system(), id: networks["listed"]})

    before = Map.new(networks, fn {name, id} -> {name, tables(id)} end)
    for name <- names, do: assert(Enum.count(before[name], fn {_, n} -> n > 0 end) >= 7)

    assert :ok = Boot.purge_deleted_networks()

    assert networks["left"] |> tables() |> Enum.filter(fn {_, n} -> n > 0 end) ==
             [{"network_status", 1}]

    for name <- names -- ["left"], do: assert(tables(networks[name]) == before[name])

    # nothing is left to remove
    assert :ok = Boot.purge_deleted_networks()
  end

  defp fill(id) do
    s = Scope.new(id)
    stores = Stores.postgres()

    :ok = stores.questions.save(s, "c1", 1, ["why?"])
    :ok = stores.idempotency.save(s, "k1", %{n: 1})
    :ok = stores.usage.record(s, %{at: DateTime.utc_now(), areas: [], result_ids: []})

    :ok =
      stores.verdicts.save(s, "h1", "c1", 1, "m", %{score: 0.5, confidence: 0.5})

    stores.uow.in_area(s, "projects", fn tx ->
      :ok = stores.graph.add(tx, %{from: "c1", to: "c2", type: :depends_on})
      :ok = stores.trays.note(tx, "ClaimPublished")
    end)

    Repo.query!(
      "INSERT INTO knowledge.vault_shredded (network_id, ref, shredded_at) VALUES ($1, 'r', now())",
      [id]
    )
  end

  # how many rows of the network each tenant table has
  defp tables(id), do: for(table <- TenantGuard.tables(), do: {table, count(table, id)})

  defp status_rows(id), do: count("network_status", id)

  defp count(table, id) do
    [[count]] =
      Tejente.Knowledge.Shared.Infrastructure.Sql.rows(
        "SELECT count(*)::int FROM knowledge.#{table} WHERE network_id = $1",
        [id]
      )

    count
  end
end
