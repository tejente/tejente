defmodule TejenteWeb.IdleNetworkTest do
  # PF12, PF13: what the scheduled processes share is theirs alone, on the composition of the web and
  # Postgres, in a network made by this test.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  alias Tejente.Knowledge.Infrastructure.Scheduler
  alias Tejente.Knowledge.Infrastructure.Scheduler.Round
  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.EctoNetworkStatus
  alias TejenteWeb.Composition
  alias TejenteWeb.Test.Operations

  @areas [
    %{
      "id" => "projects",
      "owner" => "role:partner",
      "policy" => %{"level" => "reviewed", "defaultVisibility" => "public"}
    }
  ]

  @moduletag capture_log: true

  setup_all do
    real_connections()
    use_disk_vault()
    :ok
  end

  setup do
    network = create_network(unique("idle"), @areas)
    :ok = EctoNetworkStatus.record(Scope.new(network), :active)
    member(network, "marta", :person, ["role:partner"])

    round = start_supervised!({Round, name: nil, clock: fn -> 0 end})
    test = self()

    load = fn id ->
      send(test, {:loaded, id})
      Composition.scheduled_deps(id)
    end

    %{network: network, round: round, load: load}
  end

  defp loads(network, count \\ 0) do
    receive do
      {:loaded, ^network} -> loads(network, count + 1)
    after
      0 -> count
    end
  end

  defp tick_all(c) do
    Process.put(Operations.OnlyNetwork, c.network)

    for process <- Scheduler.processes() do
      assert %{status: :ran, networks: %{} = networks} =
               Scheduler.tick(process,
                 deps: c.load,
                 round: c.round,
                 network_status: Operations.OnlyNetwork
               )

      assert {:ok, _} = networks[c.network]
    end
  end

  test "PF13 one round of every process loads the configuration of the network once", c do
    Round.during(c.round, fn -> tick_all(c) end)

    assert loads(c.network) == 1
  end

  test "PF13 a request made during a round reads its own configuration", c do
    Round.during(c.round, fn ->
      tick_all(c)

      token = member(c.network, "pedro", :person, ["role:partner"])

      {:ok, config, :active} = Composition.load_config(c.network)
      assert Map.has_key?(config.actors, "pedro")

      session = Operations.connect(c.network, token)

      assert %{"actor" => %{"id" => "pedro", "roles" => ["role:partner"]}} =
               Operations.call!(session, :whoami, %{})

      # the round still has the one it loaded before pedro joined
      shared = Round.deps(c.round, c.network, c.load)
      refute Map.has_key?(shared.scope.handle.actors, "pedro")
      assert loads(c.network) == 1
    end)
  end
end
