defmodule Tejente.Networks.ListNetworksTest do
  # WB14: the instance admin lists every network.
  use ExUnit.Case, async: true

  alias Tejente.Networks.Memberships.Application.AddMember

  alias Tejente.Networks.Networks.Application.{
    CreateNetwork,
    DeleteNetwork,
    ListNetworks,
    SuspendNetwork
  }

  alias Tejente.Networks.Test.Deps
  alias Tejente.Shared.Actor

  @admin Actor.user(
           "admin-1",
           ~w(networks.network.create networks.network.suspend networks.network.delete networks.network.list networks.membership.invite_first_admin)
         )

  test "WB14 lists every network by id with its status and member count, tombstones included" do
    deps = Deps.networks()
    {:ok, _} = CreateNetwork.run(%{actor: @admin, id: "b", name: "Beta"}, deps)
    {:ok, _} = CreateNetwork.run(%{actor: @admin, id: "a", name: "Alfa"}, deps)
    {:ok, _} = CreateNetwork.run(%{actor: @admin, id: "c", name: "Gamma"}, deps)

    :ok =
      AddMember.run(
        %{
          actor: Actor.system(),
          network: "a",
          user_id: "u1",
          actor_id: "ana",
          kind: :person,
          roles: []
        },
        deps
      )

    {:ok, _} = SuspendNetwork.run(%{actor: @admin, id: "b"}, deps)
    {:ok, _} = DeleteNetwork.run(%{actor: @admin, id: "c"}, deps)

    assert {:ok,
            [
              %{id: "a", name: "Alfa", status: :active, members: 1},
              %{id: "b", status: :suspended, members: 0},
              %{id: "c", status: :deleted}
            ]} = ListNetworks.run(%{actor: @admin}, deps)
  end

  test "WB14 only the instance admin may list networks" do
    assert {:error, {:forbidden, "networks.network.list"}} =
             ListNetworks.run(%{actor: Actor.user("u", [])}, Deps.networks())

    assert {:error, {:forbidden, "networks.network.list"}} =
             ListNetworks.run(%{actor: Actor.anonymous()}, Deps.networks())
  end
end
