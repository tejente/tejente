defmodule TejenteWeb.BootTest do
  # The scheduler lists networks through the status projection, so a network without a row is
  # invisible to every periodic process (ADR-031, TN5). The boot seeds it.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.EctoNetworkStatus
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
    networks =
      for name <- ["left", "alive", "resting", "unheard"], into: %{} do
        id = McpHelpers.create_network(name)
        # what a write that crossed the delete left, before the writes were refused
        leave_row(id)
        {name, id}
      end

    record = fn name, status ->
      :ok = EctoNetworkStatus.record(Scope.new(networks[name]), status)
    end

    record.("left", :deleted)
    record.("alive", :active)
    record.("resting", :suspended)

    assert :ok = Boot.purge_deleted_networks()

    assert Map.new(networks, fn {name, id} -> {name, question_rows(id)} end) ==
             %{"left" => 0, "alive" => 1, "resting" => 1, "unheard" => 1}
  end

  defp leave_row(id) do
    :ok =
      Tejente.Knowledge.Shared.Infrastructure.EctoQuestionCache.save(Scope.new(id), "c1", 1, [
        "why?"
      ])
  end

  defp question_rows(id), do: count("question_cache", id)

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
