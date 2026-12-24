defmodule Tejente.Networks.WakePreferenceTest do
  # MC19: a member asks to be offered the listener; off by default, and only for oneself.
  use ExUnit.Case, async: true

  alias Tejente.Networks.Memberships.Application.{AddMember, ResolveMember, SetWakePreference}
  alias Tejente.Networks.Networks.Application.CreateNetwork
  alias Tejente.Networks.Test.Deps
  alias Tejente.Shared.Actor

  @instance Actor.user("root", ~w(networks.network.create networks.membership.invite_first_admin))

  setup do
    deps = Deps.networks()
    {:ok, _} = CreateNetwork.run(%{actor: @instance, id: "estudio", name: "Estudio"}, deps)

    for {user, actor} <- [{"u-ana", "ana"}, {"u-luis", "luis"}] do
      :ok =
        AddMember.run(
          %{
            actor: Actor.system(),
            network: "estudio",
            user_id: user,
            actor_id: actor,
            kind: :person,
            roles: []
          },
          deps
        )
    end

    {:ok, deps: deps, ana: Actor.user("u-ana", ~w(networks.member.wake))}
  end

  defp wake(deps, user) do
    {:ok, member} = ResolveMember.run(%{user_id: user, network: "estudio"}, deps)
    member.wake_on_handoff
  end

  defp set(deps, actor, wake, network \\ "estudio"),
    do: SetWakePreference.run(%{actor: actor, network: network, wake: wake}, deps)

  test "MC19 off by default; a member turns their own on and off", %{deps: deps, ana: ana} do
    refute wake(deps, "u-ana")

    assert :ok = set(deps, ana, true)
    assert wake(deps, "u-ana")
    refute wake(deps, "u-luis")

    assert :ok = set(deps, ana, false)
    refute wake(deps, "u-ana")
  end

  test "MC19 not without the permission, not by an agent, not outside the network", %{
    deps: deps,
    ana: ana
  } do
    assert {:error, {:forbidden, _}} = set(deps, Actor.user("u-ana", []), true)

    agent = Actor.agent("key-1", "u-ana", ~w(networks.member.wake))
    assert {:error, {:forbidden, _}} = set(deps, agent, true)

    assert {:error, :not_member} = set(deps, ana, true, "nowhere")
    refute wake(deps, "u-ana")
  end
end
