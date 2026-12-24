defmodule Tejente.Networks.InstanceFirstAdminTest do
  # AUTH22: an actor who is not the admin of a network only invites its first administrator.
  use ExUnit.Case, async: true

  alias Tejente.Networks.Memberships.Application.{
    AcceptInvitation,
    AccountAdminRole,
    AddMember,
    CheckMemberSlot,
    CreateInvitation,
    FindMemberUser,
    FirstAdminStatus,
    WithdrawFirstInvitation
  }

  alias Tejente.Networks.Memberships.Domain.Invitation
  alias Tejente.Networks.Networks.Application.CreateNetwork
  alias Tejente.Networks.Test.{Deps, InMemoryAccountLock}
  alias Tejente.Shared.Actor

  @instance Actor.user(
              "root",
              ~w(networks.network.create networks.membership.invite_first_admin)
            )
  # the platform role `admin` holds everything
  @platform Actor.user("boss", :all)
  @outsiders [@instance, @platform]

  defp network do
    deps = Deps.networks()
    {:ok, _} = CreateNetwork.run(%{actor: @instance, id: "estudio", name: "Estudio"}, deps)
    deps
  end

  defp member(deps, user_id, actor_id, admin) do
    :ok =
      AddMember.run(
        %{
          actor: Actor.system(),
          network: "estudio",
          user_id: user_id,
          actor_id: actor_id,
          kind: :person,
          roles: [],
          admin: admin
        },
        deps
      )
  end

  defp fields(extra),
    do:
      Map.merge(
        %{
          actor: @instance,
          network: "estudio",
          email: "ana@example.com",
          actor_id: "ana",
          kind: :person,
          roles: ["role:admin"],
          admin: true
        },
        extra
      )

  defp invite(deps, extra \\ %{}), do: CreateInvitation.run(fields(extra), deps)

  defp written(deps),
    do: {deps.memberships.list("estudio"), deps.invitations.list("estudio")}

  test "AUTH22 in a network with an administrator the instance and the platform admin are refused" do
    deps = network()
    member(deps, "u-eva", "eva", true)
    before = written(deps)

    for actor <- @outsiders do
      assert {:error, :first_admin_not_needed} = invite(deps, %{actor: actor})

      input = fields(%{actor: actor, user_id: "u-ana"})
      assert {:error, {:forbidden, :network_admin}} = AddMember.run(input, deps)
      assert {:error, {:forbidden, :network_admin}} = AccountAdminRole.run(input, deps)
      assert {:error, {:forbidden, :network_admin}} = CheckMemberSlot.run(input, deps)

      assert {:error, {:forbidden, :network_admin}} =
               FindMemberUser.run(%{input | actor_id: "eva"}, deps)
    end

    assert written(deps) == before
  end

  test "AUTH22 without one, only a person named administrator with role:admin is invited" do
    deps = network()

    for actor <- @outsiders,
        wrong <- [
          %{kind: :agent},
          %{roles: []},
          %{roles: ["role:member"]},
          %{roles: ["role:admin", "role:member"]},
          %{admin: false}
        ] do
      assert {:error, {:forbidden, :network_admin}} =
               invite(deps, Map.put(wrong, :actor, actor))
    end

    assert written(deps) == {[], []}
    assert {:ok, %{invitation: %{created_by: "instance-admin", admin: true}}} = invite(deps)
    assert "first_admin:estudio" in InMemoryAccountLock.locked()
  end

  test "AUTH22 an actor with no permission to name the first administrator is refused" do
    deps = network()

    assert {:error, {:forbidden, :network_admin}} =
             invite(deps, %{actor: Actor.user("u", ~w(networks.membership.add))})
  end

  test "AUTH22 a second one is refused while the first is open, and a member who is not admin does not count" do
    deps = network()
    member(deps, "u-eva", "eva", false)
    assert {:ok, _} = invite(deps)

    assert {:error, :first_admin_not_needed} =
             invite(deps, %{email: "leo@example.com", actor_id: "leo"})
  end

  test "AUTH22 it withdraws its open invitation and makes another; the old token stops working" do
    deps = network()
    {:ok, %{invitation: first, token: old}} = invite(deps)
    input = %{actor: @instance, network: "estudio", id: first.id}

    assert :ok = WithdrawFirstInvitation.run(input, deps)
    assert {:ok, %{token: new}} = invite(deps)

    assert {:error, :invalid_invitation} =
             AcceptInvitation.run(%{user_id: "u-old", token: old}, deps)

    assert {:ok, _} = AcceptInvitation.run(%{user_id: "u-ana", token: new}, deps)
  end

  test "AUTH22 it withdraws in a network with members and no administrator, not one with" do
    deps = network()
    member(deps, "u-eva", "eva", false)
    {:ok, %{invitation: invitation}} = invite(deps)
    input = %{actor: @instance, network: "estudio", id: invitation.id}
    assert :ok = WithdrawFirstInvitation.run(input, deps)

    {:ok, %{invitation: invitation}} = invite(deps)
    member(deps, "u-leo", "leo", true)

    assert {:error, :not_withdrawable} =
             WithdrawFirstInvitation.run(%{input | id: invitation.id}, deps)

    assert {:ok, :has_admin} =
             FirstAdminStatus.run(%{actor: @instance, network: "estudio"}, deps)
  end

  test "AUTH22 only an open administrator invitation of the instance is withdrawn" do
    deps = network()
    member_invitation = stored(deps, "leo", false, "instance-admin")
    other = stored(deps, "mia", true, "eva")

    for invitation <- [member_invitation, other] do
      assert {:error, :not_withdrawable} =
               WithdrawFirstInvitation.run(
                 %{actor: @instance, network: "estudio", id: invitation.id},
                 deps
               )
    end
  end

  test "AUTH22 invitations open before the first administrator joined are still accepted" do
    deps = network()
    # made by the instance before this change: a member, not an administrator
    old = stored(deps, "leo", false, "instance-admin")
    onboarding = stored(deps, "mia", true, "instance-admin")
    token = stored(deps, "ana", true, "instance-admin").token

    assert {:ok, _} = AcceptInvitation.run(%{user_id: "u-ana", token: token}, deps)
    assert {:ok, _} = AcceptInvitation.run(%{user_id: "u-leo", token: old.token}, deps)
    assert {:ok, _} = AcceptInvitation.run(%{user_id: "u-mia", token: onboarding.token}, deps)
  end

  test "AUTH22 what the instance may know of a network: none, invited or with an administrator" do
    deps = network()
    ask = fn -> FirstAdminStatus.run(%{actor: @instance, network: "estudio"}, deps) end
    assert {:ok, :none} = ask.()

    {:ok, %{invitation: %{id: id}, token: token}} = invite(deps)
    assert {:ok, {:invited, %{id: ^id, email: "ana@example.com", withdrawable: true}}} = ask.()

    {:ok, _} = AcceptInvitation.run(%{user_id: "u-ana", token: token}, deps)
    assert {:ok, :has_admin} = ask.()

    assert {:error, {:forbidden, _}} =
             FirstAdminStatus.run(%{actor: Actor.user("u", []), network: "estudio"}, deps)
  end

  test "AUTH22 a network admin whose actor id is instance-admin invites as any admin" do
    deps = network()
    member(deps, "u-eva", "instance-admin", true)
    eva = Actor.user("u-eva", [])

    assert {:ok, %{invitation: %{created_by: "instance-admin"}}} =
             invite(deps, %{actor: eva, roles: [], admin: false})

    assert {:ok, _} =
             invite(deps, %{actor: eva, email: "leo@example.com", actor_id: "leo"})
  end

  # an invitation as it is already stored, whatever rule made it
  defp stored(deps, actor_id, admin, by) do
    {:ok, invitation, token} =
      Invitation.issue(
        %{
          network_id: "estudio",
          email: "#{actor_id}@example.com",
          actor_id: actor_id,
          kind: :person,
          roles: [],
          admin: admin,
          created_by: by
        },
        deps.clock.utc_now()
      )

    :ok = deps.invitations.save(invitation)
    Map.put(invitation, :token, token)
  end
end
