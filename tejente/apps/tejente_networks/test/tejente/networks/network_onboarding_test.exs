defmodule Tejente.Networks.NetworkOnboardingTest do
  # ON19, ON20: whether the onboarding of a network has ended, and who may read and end it.
  use ExUnit.Case, async: true

  alias Tejente.Networks.Memberships.Application.{AddMember, SetNetworkAdmin}

  alias Tejente.Networks.Networks.Application.{
    CreateNetwork,
    DeleteNetwork,
    ExportNetwork,
    SuspendNetwork
  }

  alias Tejente.Networks.Networks.Domain.NetworkId

  alias Tejente.Networks.Settings.Application.{
    EndNetworkOnboarding,
    GetNetworkOnboarding,
    RenameNetwork
  }

  alias Tejente.Networks.Test.{Deps, FixedClock, InMemoryNetworkRepository}
  alias Tejente.Shared.Actor

  @instance Actor.user(
              "root",
              ~w(networks.network.create networks.network.suspend networks.network.delete
                 networks.network.export networks.membership.invite_first_admin)
            )

  defp world do
    deps = Deps.networks()

    for id <- ["estudio", "otra"] do
      {:ok, _} = CreateNetwork.run(%{actor: @instance, id: id, name: id}, deps)
    end

    for {user, network, actor, admin} <- [
          {"u-ana", "estudio", "ana", true},
          {"u-eva", "estudio", "eva", true},
          {"u-luis", "estudio", "luis", false},
          {"u-omar", "otra", "omar", true}
        ] do
      :ok =
        AddMember.run(
          %{
            actor: Actor.system(),
            network: network,
            user_id: user,
            actor_id: actor,
            kind: :person,
            roles: [],
            admin: admin
          },
          deps
        )
    end

    deps
  end

  defp input(user, network \\ "estudio"), do: %{actor: Actor.user(user, []), network: network}
  defp read(deps, user), do: GetNetworkOnboarding.run(input(user), deps)
  defp finish(deps, user), do: EndNetworkOnboarding.run(input(user), deps)

  defp ended_at(network \\ "estudio"),
    do: InMemoryNetworkRepository.search(NetworkId.new!(network)).onboarding_ended_at

  test "ON19 a new network has its onboarding pending, and an admin of it ends it for everybody" do
    deps = world()

    assert read(deps, "u-ana") == {:ok, %{pending: true}}
    assert finish(deps, "u-ana") == :ok
    assert read(deps, "u-ana") == {:ok, %{pending: false}}
    assert read(deps, "u-eva") == {:ok, %{pending: false}}
    assert ended_at("otra") == nil
  end

  test "ON19 ending it again keeps the first date" do
    deps = world()

    :ok = finish(deps, "u-ana")
    first = ended_at()
    FixedClock.advance_days(1)

    assert finish(deps, "u-eva") == :ok
    assert ended_at() == first
  end

  test "ON20 only an admin of that network, by membership, reads or ends it" do
    deps = world()
    refused = {:error, {:forbidden, :network_admin}}

    for user <- ["u-luis", "u-omar", "root"] do
      assert read(deps, user) == refused
      assert finish(deps, user) == refused
    end

    assert GetNetworkOnboarding.run(%{actor: @instance, network: "estudio"}, deps) == refused
    assert EndNetworkOnboarding.run(%{actor: @instance, network: "estudio"}, deps) == refused
    assert ended_at() == nil
  end

  test "ON20 an admin who stops being one no longer ends it" do
    deps = world()

    {:ok, _} =
      SetNetworkAdmin.run(
        %{actor: Actor.user("u-ana", []), network: "estudio", actor_id: "eva", admin: false},
        deps
      )

    assert finish(deps, "u-eva") == {:error, {:forbidden, :network_admin}}
  end

  test "ON19 a suspended network does not show it and cannot end it" do
    deps = world()
    {:ok, _} = SuspendNetwork.run(%{actor: @instance, id: "estudio"}, deps)

    assert read(deps, "u-ana") == {:ok, %{pending: false}}
    assert finish(deps, "u-ana") == {:error, {:network_suspended, "estudio"}}
    assert ended_at() == nil
  end

  test "ON19 a deleted network is refused" do
    deps = world()
    {:ok, _} = DeleteNetwork.run(%{actor: @instance, id: "estudio"}, deps)

    assert read(deps, "u-ana") == {:error, {:network_deleted, "estudio"}}
    assert finish(deps, "u-ana") == {:error, {:network_deleted, "estudio"}}
  end

  test "ON19 another write of the network keeps the date, and no answer of a network changes" do
    deps = world()
    :ok = finish(deps, "u-ana")
    date = ended_at()

    assert RenameNetwork.run(Map.put(input("u-ana"), :name, "Estudio Norte"), deps) ==
             {:ok, %{id: "estudio", name: "Estudio Norte", status: "active"}}

    assert ended_at() == date

    {:ok, export} = ExportNetwork.run(%{actor: @instance, id: "estudio"}, deps)
    assert export["network"] == %{id: "estudio", name: "Estudio Norte", status: "active"}
  end
end
