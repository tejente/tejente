defmodule Tejente.Networks.SummarizeNetworksTest do
  # WB22: what the menu of the instance says about the networks.
  use ExUnit.Case, async: true

  alias Tejente.Networks.Memberships.Application.AddMember

  alias Tejente.Networks.Networks.Application.{
    CreateNetwork,
    DeleteNetwork,
    SummarizeNetworks,
    SuspendNetwork
  }

  alias Tejente.Networks.Test.Deps
  alias Tejente.Shared.Actor

  @admin Actor.user(
           "admin-1",
           ~w(networks.network.create networks.network.suspend networks.network.delete networks.network.list)
         )

  defp add(deps, network, user, admin) do
    :ok =
      AddMember.run(
        %{
          actor: Actor.system(),
          network: network,
          user_id: user,
          actor_id: user,
          kind: :person,
          roles: [],
          admin: admin
        },
        deps
      )
  end

  test "WB22 each network with its status and whether a member is its administrator" do
    deps = Deps.networks()

    for id <- ~w(a b c d),
        do: {:ok, _} = CreateNetwork.run(%{actor: @admin, id: id, name: id}, deps)

    add(deps, "a", "ana", true)
    add(deps, "b", "beto", false)
    {:ok, _} = SuspendNetwork.run(%{actor: @admin, id: "c"}, deps)
    {:ok, _} = DeleteNetwork.run(%{actor: @admin, id: "d"}, deps)

    assert {:ok, networks} = SummarizeNetworks.run(%{actor: @admin}, deps)

    assert [
             %{id: "a", name: "a", status: :active, has_admin: true},
             %{id: "b", status: :active, has_admin: false},
             %{id: "c", status: :suspended, has_admin: false},
             %{id: "d", status: :deleted, has_admin: false}
           ] = networks

    # nothing about people
    assert Enum.all?(networks, &(Enum.sort(Map.keys(&1)) == [:has_admin, :id, :name, :status]))
  end

  test "WB22 only who may list networks" do
    assert {:error, {:forbidden, "networks.network.list"}} =
             SummarizeNetworks.run(%{actor: Actor.user("u", [])}, Deps.networks())
  end
end
