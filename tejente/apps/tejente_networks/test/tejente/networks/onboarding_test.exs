defmodule Tejente.Networks.OnboardingTest do
  # ON10, ON11, ON16: where the onboarding of the instance stands, and what only it may do.
  use ExUnit.Case, async: true

  alias Tejente.Networks.Memberships.Application.{
    AcceptInvitation,
    AddMember,
    CreateInvitation,
    RevokeInvitation,
    UpdateMember,
    WithdrawFirstInvitation
  }

  alias Tejente.Networks.Networks.Application.{CreateNetwork, DeleteNetwork, GetSetupState}
  alias Tejente.Networks.Test.{Deps, InMemoryAccountLock}
  alias Tejente.Shared.Actor

  @instance Actor.user(
              "root",
              ~w(networks.network.create networks.network.list networks.network.delete networks.membership.invite_first_admin)
            )

  defp state(deps) do
    {:ok, state} = GetSetupState.run(%{actor: @instance}, deps)
    state
  end

  defp create(deps, id, extra \\ %{}),
    do:
      CreateNetwork.run(
        Map.merge(%{actor: @instance, id: id, name: String.capitalize(id)}, extra),
        deps
      )

  defp invite(deps, extra \\ %{}),
    do:
      CreateInvitation.run(
        Map.merge(
          %{
            actor: @instance,
            network: "estudio",
            email: "ana@example.com",
            actor_id: "ana",
            kind: :person,
            roles: ["role:admin"],
            admin: true,
            first_admin: true
          },
          extra
        ),
        deps
      )

  defp advance(days), do: Tejente.Networks.Test.FixedClock.advance_days(days)

  test "ON10 it goes from no network to naming its administrator to over" do
    deps = Deps.networks()
    assert state(deps) == :no_network

    {:ok, _} = create(deps, "estudio")
    assert state(deps) == {:needs_admin, %{id: "estudio", name: "Estudio"}}

    {:ok, %{token: token}} = invite(deps)
    assert state(deps) == :done

    {:ok, _} = AcceptInvitation.run(%{user_id: "u-ana", token: token}, deps)
    assert state(deps) == :done
  end

  test "ON10 a member added by hand ends it" do
    deps = Deps.networks()
    {:ok, _} = create(deps, "estudio")

    :ok =
      AddMember.run(
        %{
          actor: Actor.system(),
          network: "estudio",
          user_id: "u-ana",
          actor_id: "ana",
          kind: :person
        },
        deps
      )

    assert state(deps) == :done
  end

  test "ON10 a second network ends it, and deleted ones keep counting" do
    deps = Deps.networks()
    {:ok, _} = create(deps, "norte")
    {:ok, _} = create(deps, "sur")
    assert state(deps) == :done

    {:ok, _} = DeleteNetwork.run(%{actor: @instance, id: "norte"}, deps)
    assert state(deps) == :done
  end

  test "ON10 only who may list networks asks" do
    assert {:error, {:forbidden, _}} =
             GetSetupState.run(%{actor: Actor.user("u", [])}, Deps.networks())
  end

  test "ON11 the first network is refused once there is one, whatever its address" do
    deps = Deps.networks()
    assert {:ok, _} = create(deps, "estudio", %{first: true})
    assert InMemoryAccountLock.locked() != []

    assert {:error, :not_first_network} = create(deps, "norte", %{first: true})
    assert {:error, {:already_exists, _, _}} = create(deps, "estudio", %{first: true})
    assert {:ok, _} = create(deps, "norte")
  end

  test "ON16 one first administrator: the second invitation is refused" do
    deps = Deps.networks()
    {:ok, _} = create(deps, "estudio")
    assert {:ok, _} = invite(deps)

    assert {:error, :first_admin_not_needed} =
             invite(deps, %{email: "eva@example.com", actor_id: "eva"})
  end

  test "ON16 an expired or withdrawn invitation is not open" do
    deps = Deps.networks()
    {:ok, _} = create(deps, "estudio")
    {:ok, %{invitation: invitation}} = invite(deps)

    advance(8)
    assert {:needs_admin, _} = state(deps)
    advance(-8)
    assert state(deps) == :done

    # the instance account is no admin of the network: the ordinary revoke refuses it
    assert {:error, {:forbidden, :network_admin}} =
             RevokeInvitation.run(
               %{actor: @instance, network: "estudio", id: invitation.id},
               deps
             )

    assert :ok =
             WithdrawFirstInvitation.run(
               %{actor: @instance, network: "estudio", id: invitation.id},
               deps
             )

    assert {:needs_admin, _} = state(deps)
    assert {:ok, _} = invite(deps)
  end

  test "ON16 withdrawing is only for the invitation of a network nobody is in" do
    deps = Deps.networks()
    {:ok, _} = create(deps, "estudio")
    {:ok, %{invitation: invitation, token: token}} = invite(deps)
    input = %{actor: @instance, network: "estudio", id: invitation.id}

    assert {:error, {:forbidden, _}} =
             WithdrawFirstInvitation.run(%{input | actor: Actor.user("u", [])}, deps)

    {:ok, _} = AcceptInvitation.run(%{user_id: "u-ana", token: token}, deps)

    assert {:error, :not_withdrawable} = WithdrawFirstInvitation.run(input, deps)

    ana = Actor.user("u-ana", [])

    {:ok, %{invitation: theirs}} =
      CreateInvitation.run(
        %{
          actor: ana,
          network: "estudio",
          email: "eva@example.com",
          actor_id: "eva",
          kind: :person,
          roles: []
        },
        deps
      )

    assert {:error, :not_withdrawable} =
             WithdrawFirstInvitation.run(%{input | id: theirs.id}, deps)
  end

  test "ON15 a display name is checked before anything is written" do
    assert :ok = UpdateMember.check_name("Ana Ruiz")

    for bad <- ["", "  ", "ana@example.com", "role:admin", String.duplicate("a", 61), nil] do
      assert {:error, {:invalid, _, :name}} = UpdateMember.check_name(bad)
    end
  end
end
