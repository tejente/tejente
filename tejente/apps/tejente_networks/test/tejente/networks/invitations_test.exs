defmodule Tejente.Networks.InvitationsTest do
  # IV1..IV4: invite by link, single use, one refusal message, accept creates the membership.
  use ExUnit.Case, async: true

  alias Tejente.Networks.Memberships.Application.{
    AcceptInvitation,
    AddMember,
    CreateInvitation,
    FindInvitation,
    ListInvitations,
    RemoveMember,
    ResendInvitation,
    RevokeInvitation
  }

  alias Tejente.Networks.Memberships.Domain.Invitation
  alias Tejente.Networks.Networks.Application.{CreateNetwork, DeleteNetwork}
  alias Tejente.Networks.Test.{Catalog, Deps, FixedClock}
  alias Tejente.Shared.Actor

  @instance Actor.user(
              "root",
              ~w(networks.network.create networks.network.delete networks.membership.invite_first_admin)
            )
  @ana Actor.user("u-ana", [])

  defp world do
    deps = Deps.networks()
    {:ok, _} = CreateNetwork.run(%{actor: @instance, id: "estudio", name: "Estudio"}, deps)
    Catalog.seed(deps, "estudio", ["role:site-manager"])

    :ok =
      AddMember.run(
        %{
          actor: Actor.system(),
          network: "estudio",
          user_id: "u-ana",
          actor_id: "ana",
          kind: :person,
          roles: [],
          admin: true
        },
        deps
      )

    deps
  end

  defp invite(deps, fields \\ %{}) do
    CreateInvitation.run(
      Map.merge(
        %{
          actor: @ana,
          network: "estudio",
          email: "nuria@estudio.es",
          actor_id: "nuria",
          kind: :person,
          roles: ["role:site-manager"]
        },
        fields
      ),
      deps
    )
  end

  test "IV1 an admin creates an invitation; the token is shown once and only its hash is kept" do
    deps = world()
    assert {:ok, %{invitation: i, token: "inv_" <> _ = token}} = invite(deps)
    assert i.token_hash == Invitation.hash(token)
    refute inspect(deps.invitations.list("estudio")) =~ token
    assert DateTime.diff(i.expires_at, FixedClock.utc_now()) == 7 * 86_400

    assert {:ok, [%{email: "nuria@estudio.es", state: :pending} = listed]} =
             ListInvitations.run(%{actor: @ana, network: "estudio"}, deps)

    refute Map.has_key?(listed, :token_hash)
  end

  test "IV1 only an admin of that network invites; the e-mail and actor name are checked" do
    deps = world()
    assert {:error, {:forbidden, :network_admin}} = invite(deps, %{actor: Actor.user("u-x", [])})
    assert {:error, {:invalid, Invitation, :email}} = invite(deps, %{email: "nope"})
    assert {:error, {:invalid, _, :actor_id}} = invite(deps, %{actor_id: "Bad Name"})
    assert {:error, {:invalid, _, :roles}} = invite(deps, %{roles: ["partner"]})
    assert {:error, :actor_taken} = invite(deps, %{actor_id: "ana"})
    assert {:ok, _} = invite(deps)
    assert {:error, :actor_taken} = invite(deps, %{email: "other@estudio.es"})
  end

  test "IV3 accepting creates the membership with its roles and admin flag, once" do
    deps = world()
    {:ok, %{token: token}} = invite(deps, %{admin: true})

    assert {:ok, %{network: "estudio", actor_id: "nuria"}} =
             AcceptInvitation.run(%{user_id: "u-nuria", token: token}, deps)

    assert %{actor_id: "nuria", roles: ["role:site-manager"], admin: true} =
             deps.memberships.search("u-nuria", "estudio")

    # the link is single use
    assert {:error, :invalid_invitation} =
             AcceptInvitation.run(%{user_id: "u-other", token: token}, deps)

    assert {:ok, [%{state: :accepted}]} =
             ListInvitations.run(%{actor: @ana, network: "estudio"}, deps)
  end

  test "IV2 unknown, expired, revoked, used and deleted-network tokens all give the same refusal" do
    deps = world()
    {:ok, %{invitation: i, token: token}} = invite(deps)
    refusal = {:error, :invalid_invitation}

    assert refusal == FindInvitation.run("inv_nope_nope", deps)
    assert refusal == FindInvitation.run(nil, deps)
    assert refusal == AcceptInvitation.run(%{user_id: "u", token: "inv_nope_nope"}, deps)
    assert {:ok, %{network_name: "Estudio", actor_id: "nuria"}} = FindInvitation.run(token, deps)

    :ok = RevokeInvitation.run(%{actor: @ana, network: "estudio", id: i.id}, deps)
    assert refusal == FindInvitation.run(token, deps)
    assert refusal == AcceptInvitation.run(%{user_id: "u", token: token}, deps)

    {:ok, %{token: second}} = invite(deps)
    FixedClock.advance_days(8)
    assert refusal == FindInvitation.run(second, deps)
    assert refusal == AcceptInvitation.run(%{user_id: "u", token: second}, deps)

    assert {:ok, [%{state: :expired}, %{state: :revoked}]} =
             ListInvitations.run(%{actor: @ana, network: "estudio"}, deps)
  end

  test "IV2 an invitation of a deleted network is refused" do
    deps = world()
    {:ok, %{token: token}} = invite(deps)
    {:ok, _} = DeleteNetwork.run(%{actor: @instance, id: "estudio"}, deps)
    assert {:error, :invalid_invitation} = FindInvitation.run(token, deps)

    assert {:error, :invalid_invitation} =
             AcceptInvitation.run(%{user_id: "u", token: token}, deps)
  end

  test "IV3 a user already in the network is told so, and the invitation stays open" do
    deps = world()
    {:ok, %{token: token}} = invite(deps)

    assert {:error, {:already_member, "estudio"}} =
             AcceptInvitation.run(%{user_id: "u-ana", token: token}, deps)

    assert {:ok, _} = FindInvitation.run(token, deps)
  end

  test "IV3 a name reserved by a member who left cannot be taken by an invitation made before" do
    deps = world()

    :ok =
      AddMember.run(
        %{
          actor: Actor.system(),
          network: "estudio",
          user_id: "u-luis",
          actor_id: "luis",
          kind: :person,
          roles: []
        },
        deps
      )

    :ok = RemoveMember.run(%{actor: @ana, network: "estudio", actor_id: "luis"}, deps)

    assert {:error, :actor_reserved} = invite(deps, %{actor_id: "luis"})
    # an invitation issued before the removal cannot take the reserved name either
    {:ok, %{token: token}} = invite(deps, %{actor_id: "pablo"})
    deps.memberships.reserve_actor("estudio", "pablo")
    assert {:error, :actor_taken} = AcceptInvitation.run(%{user_id: "u-p", token: token}, deps)
  end

  test "IV4 resending issues a new token: the old link stops working and the expiry restarts" do
    deps = world()
    {:ok, %{invitation: i, token: old}} = invite(deps)
    FixedClock.advance_days(5)

    assert {:ok, %{token: fresh, invitation: again}} =
             ResendInvitation.run(%{actor: @ana, network: "estudio", id: i.id}, deps)

    assert fresh != old
    assert {:error, :invalid_invitation} = FindInvitation.run(old, deps)
    assert {:ok, _} = FindInvitation.run(fresh, deps)
    assert DateTime.diff(again.expires_at, FixedClock.utc_now()) == 7 * 86_400

    assert {:ok, _} = AcceptInvitation.run(%{user_id: "u-nuria", token: fresh}, deps)

    assert {:error, :not_pending} =
             ResendInvitation.run(%{actor: @ana, network: "estudio", id: i.id}, deps)

    assert {:error, :not_pending} =
             RevokeInvitation.run(%{actor: @ana, network: "estudio", id: i.id}, deps)
  end

  test "IV1 invitations of one network cannot be seen or revoked from another" do
    deps = world()
    {:ok, _} = CreateNetwork.run(%{actor: @instance, id: "otra", name: "Otra"}, deps)

    :ok =
      AddMember.run(
        %{
          actor: Actor.system(),
          network: "otra",
          user_id: "u-pepe",
          actor_id: "pepe",
          kind: :person,
          roles: [],
          admin: true
        },
        deps
      )

    {:ok, %{invitation: i}} = invite(deps)

    pepe = Actor.user("u-pepe", [])
    assert {:ok, []} = ListInvitations.run(%{actor: pepe, network: "otra"}, deps)

    assert {:error, :not_found} =
             RevokeInvitation.run(%{actor: pepe, network: "otra", id: i.id}, deps)

    assert {:error, {:forbidden, :network_admin}} =
             ListInvitations.run(%{actor: pepe, network: "estudio"}, deps)
  end

  test "AUTH21 a platform account cannot accept or be added; the invitation stays open" do
    deps = world()
    {:ok, %{token: token}} = invite(deps)
    Tejente.Networks.Test.InMemoryPlatformAccounts.mark("u-staff")

    assert {:error, :account_not_eligible} =
             AcceptInvitation.run(%{user_id: "u-staff", token: token}, deps)

    assert {:error, :account_not_eligible} =
             AddMember.run(
               %{
                 actor: Actor.system(),
                 network: "estudio",
                 user_id: "u-staff",
                 actor_id: "staff",
                 kind: :person,
                 roles: [],
                 admin: false
               },
               deps
             )

    assert deps.memberships.search("u-staff", "estudio") == nil
    assert {:ok, _} = AcceptInvitation.run(%{user_id: "u-nuria", token: token}, deps)
  end
end
