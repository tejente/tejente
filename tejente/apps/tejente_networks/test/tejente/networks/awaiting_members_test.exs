defmodule Tejente.Networks.AwaitingMembersTest do
  # NI18, NI19, NI20 (SPRINT-182): the administrators of an imported network invite those who wait, correct their
  # e-mail or discard them.
  use ExUnit.Case, async: true

  alias Tejente.Networks.Memberships.Application.{
    AcceptInvitation,
    AddMember,
    ChangeAwaitingEmail,
    DiscardAwaiting,
    InviteAwaiting,
    ListAwaiting,
    ResendInvitation
  }

  alias Tejente.Networks.Memberships.Domain.Invitation
  alias Tejente.Networks.Networks.Application.CreateNetwork
  alias Tejente.Networks.Networks.Domain.Registration
  alias Tejente.Networks.Test.{Catalog, Deps, FixedClock}
  alias Tejente.Networks.Test.InMemoryAccountLock, as: Lock
  alias Tejente.Networks.Test.InMemoryMembershipRepository, as: Memberships
  alias Tejente.Shared.Actor

  @instance Actor.user("root", ~w(networks.network.create networks.membership.invite_first_admin))
  @ana Actor.user("u-ana", [])

  defp world(waiting \\ [waits()]) do
    deps = Deps.networks()
    {:ok, _} = CreateNetwork.run(%{actor: @instance, id: "estudio", name: "Estudio"}, deps)
    Catalog.seed(deps, "estudio", ["role:site-manager", "role:buyer"])
    :ok = add(deps, "u-ana", "ana", true)
    Memberships.put_awaiting("estudio", waiting)
    deps
  end

  defp waits(fields \\ %{}) do
    Map.merge(
      %{
        actor_id: "pepe",
        name: "José Pérez",
        email: "jose@estudio.es",
        kind: :person,
        roles: ["role:site-manager"],
        admin: false,
        role_until: %{},
        role_reason: %{}
      },
      fields
    )
  end

  defp add(deps, user, actor_id, admin \\ false),
    do:
      AddMember.run(
        %{
          actor: Actor.system(),
          network: "estudio",
          user_id: user,
          actor_id: actor_id,
          kind: :person,
          roles: [],
          admin: admin
        },
        deps
      )

  defp input(fields \\ %{}),
    do:
      Map.merge(
        %{
          actor: @ana,
          network: "estudio",
          actor_id: "pepe",
          email: "jose@estudio.es",
          user_id: nil
        },
        fields
      )

  # a network born from open registration has a limit of invitations a day; its origin is never changed by a
  # save, so it is written straight on the store
  defp limit_invitations(deps, limit) do
    key = {Tejente.Networks.Test.InMemoryNetworkRepository, :networks}
    Process.put(key, Map.update!(Process.get(key), "estudio", &%{&1 | origin: :open}))
    :ok = deps.registration.save(%Registration{invitations_per_day: limit})
  end

  defp invitations(deps), do: deps.invitations.list("estudio")

  defp log(deps),
    do: deps.admin_log.list("estudio", %{limit: 100}) |> Enum.map(&{&1.event, &1.on})

  test "NI18 an administrator sees who waits, with their roles and whether they would administer" do
    past = DateTime.add(FixedClock.utc_now(), -3600)

    deps =
      world([
        waits(%{
          admin: true,
          roles: ["role:site-manager", "role:buyer", "role:gone"],
          role_until: %{"role:buyer" => past}
        })
      ])

    assert {:ok, [member]} = ListAwaiting.run(%{actor: @ana, network: "estudio"}, deps)
    assert member.actor_id == "pepe"
    assert member.name == "José Pérez"
    assert member.email == "jose@estudio.es"
    assert member.admin
    assert member.roles == ["role:site-manager"]
    assert member.ended == ["role:buyer"]
    assert member.gone == ["role:gone"]
    assert member.invitation == :none
  end

  test "NI18 who does not administer the network reads nothing of who waits" do
    deps = world()
    :ok = add(deps, "u-eva", "eva")

    for actor <- [Actor.user("u-eva", []), @instance, nil] do
      assert {:error, {:forbidden, :network_admin}} =
               ListAwaiting.run(%{actor: actor, network: "estudio"}, deps)

      for use_case <- [InviteAwaiting, DiscardAwaiting, ChangeAwaitingEmail] do
        assert {:error, {:forbidden, :network_admin}} =
                 use_case.run(input(%{actor: actor, email: "x@estudio.es"}), deps)
      end
    end
  end

  test "NI19 the invitation keeps their actor id, roles and administrator flag, and accepting gives the name" do
    past = DateTime.add(FixedClock.utc_now(), -3600)
    future = DateTime.add(FixedClock.utc_now(), 86_400)

    deps =
      world([
        waits(%{
          admin: true,
          roles: ["role:site-manager", "role:buyer", "role:gone"],
          role_until: %{"role:buyer" => past, "role:site-manager" => future},
          role_reason: %{"role:site-manager" => "in charge"}
        })
      ])

    assert {:ok, %{invitation: invitation, token: token, dropped: ["role:gone"]}} =
             InviteAwaiting.run(input(), deps)

    assert invitation.actor_id == "pepe"
    assert invitation.email == "jose@estudio.es"
    assert invitation.roles == ["role:site-manager"]
    assert invitation.admin
    assert {"invitation.sent", "pepe"} in log(deps)

    assert {:ok, _} = AcceptInvitation.run(%{user_id: "u-jose", token: token}, deps)
    member = deps.memberships.search("u-jose", "estudio")
    assert member.name == "José Pérez"
    assert member.role_until == %{"role:site-manager" => future}
    assert member.role_reason == %{"role:site-manager" => "in charge"}
    assert deps.memberships.awaiting("estudio") == []
  end

  test "NI19 inviting again makes one invitation" do
    deps = world()
    assert {:ok, %{invitation: _}} = InviteAwaiting.run(input(), deps)
    assert {:ok, :already_invited} = InviteAwaiting.run(input(), deps)
    assert [_] = invitations(deps)

    assert {:ok, [%{invitation: :pending}]} =
             ListAwaiting.run(%{actor: @ana, network: "estudio"}, deps)
  end

  test "NI19 a platform account is refused at inviting, without saying why" do
    deps = world()
    Tejente.Networks.Test.InMemoryPlatformAccounts.mark("u-root")

    assert {:error, :account_not_eligible} =
             InviteAwaiting.run(input(%{user_id: "u-root"}), deps)

    assert invitations(deps) == []
    assert [_] = deps.memberships.awaiting("estudio")
  end

  test "NI19 an account already in the network, no e-mail, or nobody of that id" do
    deps = world([waits(), waits(%{actor_id: "bot", name: nil, email: nil})])

    assert {:error, {:already_member, "estudio"}} =
             InviteAwaiting.run(input(%{user_id: "u-ana"}), deps)

    assert {:error, :no_email} = InviteAwaiting.run(input(%{actor_id: "bot"}), deps)

    assert {:error, {:not_found, :awaiting, "nobody"}} =
             InviteAwaiting.run(input(%{actor_id: "nobody"}), deps)
  end

  test "NI19 past the invitations of a day (OR6) it is refused and the person goes on waiting" do
    deps = world()
    limit_invitations(deps, 0)

    assert {:error, {:invitation_limit, 0}} = InviteAwaiting.run(input(), deps)
    assert invitations(deps) == []
    assert [_] = deps.memberships.awaiting("estudio")
  end

  test "NI19 their own invitation can be sent again" do
    deps = world()
    {:ok, %{invitation: %Invitation{id: id}}} = InviteAwaiting.run(input(), deps)

    assert {:ok, %{token: _}} =
             ResendInvitation.run(%{actor: @ana, network: "estudio", id: id}, deps)
  end

  test "NI20 a corrected e-mail revokes the invitation sent to the old one" do
    deps = world([waits(), waits(%{actor_id: "luz", name: "Luz", email: "luz@estudio.es"})])
    {:ok, %{token: token}} = InviteAwaiting.run(input(), deps)

    assert {:error, :email_taken} =
             ChangeAwaitingEmail.run(input(%{email: "LUZ@estudio.es"}), deps)

    assert {:error, :invalid_email} = ChangeAwaitingEmail.run(input(%{email: "nonsense"}), deps)
    assert :ok = ChangeAwaitingEmail.run(input(%{email: " j.perez@estudio.es "}), deps)

    assert Enum.find(deps.memberships.awaiting("estudio"), &(&1.actor_id == "pepe")).email ==
             "j.perez@estudio.es"

    assert [%{status: :revoked}] = invitations(deps)
    assert {"member.awaiting_changed", "pepe"} in log(deps)

    assert {:error, :invalid_invitation} =
             AcceptInvitation.run(%{user_id: "u-jose", token: token}, deps)

    assert {:ok, %{invitation: %{email: "j.perez@estudio.es"}}} =
             InviteAwaiting.run(input(%{email: "j.perez@estudio.es"}), deps)
  end

  test "NI20 who is discarded stops waiting, their link stops working and their name is not given again" do
    deps = world()
    {:ok, %{token: token}} = InviteAwaiting.run(input(), deps)

    assert :ok = DiscardAwaiting.run(input(), deps)
    assert deps.memberships.awaiting("estudio") == []
    assert deps.memberships.actor_reserved?("estudio", "pepe")
    assert [%{status: :revoked}] = invitations(deps)
    assert {"member.awaiting_discarded", "pepe"} in log(deps)
    assert Enum.any?(Tejente.EventBus.InMemory.published(), &match?(%{actor_id: "pepe"}, &1))

    assert {:error, :invalid_invitation} =
             AcceptInvitation.run(%{user_id: "u-jose", token: token}, deps)

    assert {:error, {:not_found, :awaiting, "pepe"}} = DiscardAwaiting.run(input(), deps)
  end

  test "NI19 a window that shows an old e-mail invites nobody: the account was looked up with that one" do
    deps = world()
    :ok = ChangeAwaitingEmail.run(input(%{email: "root@estudio.es"}), deps)

    assert {:error, :email_changed} = InviteAwaiting.run(input(), deps)
    assert {:error, :email_changed} = InviteAwaiting.run(input(%{email: nil}), deps)
    assert invitations(deps) == []
  end

  defp configure(deps, areas) do
    settings = deps.settings.search("estudio")
    :ok = deps.settings.save(%{settings | areas: areas})
  end

  defp area(id, owner, policy \\ %{}), do: %{"id" => id, "owner" => owner, "policy" => policy}

  defp governs?(deps) do
    {:ok, [%{governs: governs}]} = ListAwaiting.run(%{actor: @ana, network: "estudio"}, deps)
    governs
  end

  test "NI18 who owns or decides in some area is told apart, however the network grants it" do
    deps = world([waits(%{roles: ["role:buyer"]})])
    configure(deps, [area("projects", "role:site-manager"), area("buying", "role:site-manager")])
    refute governs?(deps)

    # the usual way: the configuration of an area names the role as its owner
    configure(deps, [area("projects", "role:buyer")])
    assert governs?(deps)

    configure(deps, [area("projects", "role:site-manager")])
    :ok = deps.roles.put_cell("estudio", "role:buyer", "projects", "decide")
    assert governs?(deps)

    :ok = deps.roles.put_cell("estudio", "role:buyer", "projects", "write")
    refute governs?(deps)

    buyer = Enum.find(deps.roles.list("estudio"), &(&1.id == "role:buyer"))
    :ok = deps.roles.update(%{buyer | area_scope: :all, area_level: "read"})
    assert governs?(deps)
  end

  test "NI18 role:admin governs, whatever the catalog kept of it" do
    deps = world([waits(%{roles: ["role:admin"]})])
    Catalog.seed(deps, "estudio", ["role:admin"])
    assert governs?(deps)
  end

  test "NI18 a delegation to who waits lets them decide, while it lasts" do
    deps = world([waits(%{roles: []})])
    rule = &%{"delegations" => [Map.merge(%{"to" => "pepe", "actions" => ["approve"]}, &1)]}

    configure(deps, [area("projects", "role:site-manager", rule.(%{}))])
    assert governs?(deps)

    past = FixedClock.utc_now() |> DateTime.add(-3600) |> DateTime.to_iso8601()
    configure(deps, [area("projects", "role:site-manager", rule.(%{"until" => past}))])
    refute governs?(deps)
  end

  test "NI20 an e-mail of somebody who is already a member is refused when it is written" do
    deps = world()

    assert {:error, {:already_member, "estudio"}} =
             ChangeAwaitingEmail.run(input(%{email: "ana@estudio.es", user_id: "u-ana"}), deps)

    # an account that is no member of this network is said nothing of
    assert :ok =
             ChangeAwaitingEmail.run(
               input(%{email: "eva@estudio.es", user_id: "u-eva"}),
               deps
             )
  end

  # two at once would otherwise let who has just joined be discarded: the same lock, and account first
  test "NI19 NI20 inviting, accepting, discarding and correcting take one lock, the account first" do
    deps = world()
    {:ok, %{token: token}} = InviteAwaiting.run(input(%{user_id: "u-jose"}), deps)

    assert ["u-jose", "awaiting:estudio" | _] =
             Enum.drop_while(Lock.locked(), &(&1 != "u-jose"))

    Process.delete(Lock)
    {:ok, _} = AcceptInvitation.run(%{user_id: "u-jose", token: token}, deps)
    assert ["u-jose", "awaiting:estudio" | _] = Lock.locked()

    assert {:error, {:not_found, :awaiting, "pepe"}} = DiscardAwaiting.run(input(), deps)
    refute deps.memberships.actor_reserved?("estudio", "pepe")
  end
end
