defmodule TejenteWeb.BootTest do
  # The scheduler lists networks through the status projection, so a network without a row is
  # invisible to every periodic process (ADR-031, TN5). The boot seeds it.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Knowledge.Shared.Domain.Scope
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

  defp status_rows(id) do
    [[count]] =
      Tejente.Knowledge.Shared.Infrastructure.Sql.rows(
        "SELECT count(*)::int FROM knowledge.network_status WHERE network_id = $1",
        [id]
      )

    count
  end
end
