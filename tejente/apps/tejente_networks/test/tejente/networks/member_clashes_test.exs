defmodule Tejente.Networks.MemberClashesTest do
  # NI12 (SPRINT-181): who waits since an import keeps their actor id and their name, against every writer.
  use ExUnit.Case, async: true

  alias Tejente.Networks.Memberships.Application.{
    AcceptInvitation,
    AddMember,
    CreateInvitation,
    UpdateMember
  }

  alias Tejente.Networks.Memberships.Domain.{Invitation, Membership}
  alias Tejente.Networks.Networks.Application.CreateNetwork
  alias Tejente.Networks.Test.{Catalog, Deps}
  alias Tejente.Networks.Test.InMemoryMembershipRepository, as: Memberships
  alias Tejente.Shared.Actor

  @instance Actor.user("root", ~w(networks.network.create networks.membership.invite_first_admin))
  @ana Actor.user("u-ana", [])

  defp world(waiting \\ [waits()]) do
    deps = Deps.networks()
    {:ok, _} = CreateNetwork.run(%{actor: @instance, id: "estudio", name: "Estudio"}, deps)
    Catalog.seed(deps, "estudio", ["role:site-manager"])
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

  defp invite(deps, fields \\ %{}),
    do:
      CreateInvitation.run(
        Map.merge(
          %{
            actor: @ana,
            network: "estudio",
            email: "nuria@estudio.es",
            actor_id: "nuria",
            kind: :person,
            roles: []
          },
          fields
        ),
        deps
      )

  defp rename(deps, actor_id, name),
    do:
      UpdateMember.run(
        %{actor: @ana, network: "estudio", actor_id: actor_id, name: name, add_roles: []},
        deps
      )

  test "NI12 a member cannot take the name or the actor id of who waits" do
    deps = world()

    for name <- ["josé pérez", "PEPE"] do
      assert {:error, :name_taken} = rename(deps, "ana", name)
    end

    assert {:ok, _} = rename(deps, "ana", "Ana Ruiz")
  end

  test "NI12 a member who already has such a name can still be edited and keeps it" do
    deps = world([])
    {:ok, _} = rename(deps, "ana", "José Pérez")
    Memberships.put_awaiting("estudio", [waits()])

    assert {:ok, _} = rename(deps, "ana", "José Pérez")
  end

  test "NI12 nobody is added with the actor id or the name of who waits" do
    deps = world([waits(%{name: "jefe"})])

    for actor_id <- ["pepe", "jefe"] do
      assert {:error, {:already_exists, Membership, ^actor_id}} = add(deps, "u-2", actor_id)
    end
  end

  test "NI12 the e-mail of who waits is not invited under another actor id" do
    deps = world()

    assert {:error, {:awaiting_member, "pepe"}} = invite(deps, %{email: " Jose@Estudio.es "})
    assert deps.invitations.list("estudio") == []
    assert {:ok, _} = invite(deps)
  end

  test "NI12 an invitation made before never takes the name of who waits as actor id" do
    deps = world([])
    {:ok, %{token: token}} = invite(deps)
    Memberships.put_awaiting("estudio", [waits(%{name: "Nuria"})])

    assert {:error, :actor_taken} = AcceptInvitation.run(%{user_id: "u-n", token: token}, deps)
  end

  test "NI12 who joins and finds their name taken joins without it, with their actor id and roles" do
    deps = world([])
    {:ok, _} = rename(deps, "ana", "José Pérez")

    {:ok, %{token: token}} =
      invite(deps, %{email: "jose@estudio.es", actor_id: "pepe", roles: ["role:site-manager"]})

    Memberships.put_awaiting("estudio", [waits()])

    assert {:ok, %{actor_id: "pepe"}} =
             AcceptInvitation.run(%{user_id: "u-pepe", token: token}, deps)

    assert %{name: nil, roles: ["role:site-manager"]} =
             deps.memberships.search("u-pepe", "estudio")

    assert Memberships.awaiting("estudio") == []
  end

  describe "the form of what is written (NI3)" do
    test "NI3 no writer takes an actor id longer than a package carries" do
      deps = world([])
      long = "a" <> String.duplicate("b", 300)

      assert {:error, {:invalid, _, :actor_id}} = add(deps, "u-2", long)
      assert {:error, {:invalid, _, :actor_id}} = invite(deps, %{actor_id: long})

      assert :ok = add(deps, "u-3", String.slice(long, 0, 300))
    end

    test "NI3 an e-mail is one rule, with no limit of its own" do
      deps = world([])

      assert {:ok, %{invitation: %Invitation{email: "o'brien@estudio.es"}}} =
               invite(deps, %{email: "o'brien@estudio.es"})
    end
  end
end
