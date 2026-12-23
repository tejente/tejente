defmodule Tejente.Networks.ListMyNetworksTest do
  # WB5: the networks of a user, with its papel in each.
  use ExUnit.Case, async: true

  alias Tejente.Networks.Memberships.Application.{AddMember, ListMyNetworks}
  alias Tejente.Networks.Networks.Application.{CreateNetwork, DeleteNetwork, SuspendNetwork}
  alias Tejente.Networks.Test.{Catalog, Deps}
  alias Tejente.Shared.Actor

  @admin Actor.user(
           "admin-1",
           ~w(networks.network.create networks.network.suspend networks.network.delete networks.membership.invite_first_admin)
         )

  defp network(deps, id, name) do
    {:ok, _} = CreateNetwork.run(%{actor: @admin, id: id, name: name}, deps)
    Catalog.seed(deps, id, ["role:site-manager"])
  end

  defp member(deps, network, user, actor, roles),
    do:
      :ok =
        AddMember.run(
          %{
            actor: Actor.system(),
            network: network,
            user_id: user,
            actor_id: actor,
            kind: :person,
            roles: roles
          },
          deps
        )

  test "WB5 lists the networks of a user with its actor and roles in each, by name" do
    deps = Deps.networks()
    network(deps, "obras", "Obras públicas")
    network(deps, "estudio", "Estudio de arquitectura")
    network(deps, "otra", "Otra")
    member(deps, "estudio", "u1", "ana", ["role:site-manager"])
    member(deps, "obras", "u1", "ana-consulta", [])
    member(deps, "otra", "u2", "luis", [])

    assert {:ok, [first, second]} = ListMyNetworks.run("u1", deps)

    assert %{
             id: "estudio",
             name: "Estudio de arquitectura",
             status: :active,
             actor_id: "ana",
             roles: ["role:site-manager"]
           } = first

    assert %{id: "obras", actor_id: "ana-consulta"} = second
    assert {:ok, []} = ListMyNetworks.run("admin-1", deps)
  end

  test "WB5 shows a suspended network as such and never a deleted one" do
    deps = Deps.networks()
    network(deps, "a", "A")
    network(deps, "b", "B")
    member(deps, "a", "u1", "ana", [])
    member(deps, "b", "u1", "ana", [])
    {:ok, _} = SuspendNetwork.run(%{actor: @admin, id: "a"}, deps)
    {:ok, _} = DeleteNetwork.run(%{actor: @admin, id: "b"}, deps)

    assert {:ok, [%{id: "a", status: :suspended}]} = ListMyNetworks.run("u1", deps)
  end
end
