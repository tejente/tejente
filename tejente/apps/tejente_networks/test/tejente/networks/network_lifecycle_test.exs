defmodule Tejente.Networks.NetworkLifecycleTest do
  use ExUnit.Case, async: true

  alias Tejente.Networks.Memberships.Application.{AddMember, ResolveMember}

  alias Tejente.Networks.Networks.Application.{
    CreateNetwork,
    DeleteNetwork,
    ExportNetwork,
    ResumeNetwork,
    SuspendNetwork
  }

  alias Tejente.Networks.Test.Deps

  alias Tejente.NetworksContracts.{
    NetworkCreated,
    NetworkDeleted,
    NetworkResumed,
    NetworkSuspended
  }

  alias Tejente.Shared.Actor

  @lifecycle ~w(networks.network.create networks.network.suspend networks.network.resume networks.network.export networks.network.delete networks.membership.invite_first_admin)
  @areas [
    %{
      "id" => "sales",
      "owner" => "role:sales-lead",
      "policy" => %{"level" => "reviewed", "ttl" => "P1Y"}
    }
  ]

  defp admin, do: Actor.user("admin-1", @lifecycle)
  defp member_user, do: Actor.user("user-ana", ["knowledge.claim.propose"])

  defp create(id, deps, actor \\ admin()),
    do:
      CreateNetwork.run(
        %{actor: actor, id: id, name: String.capitalize(id), settings: %{areas: @areas}},
        deps
      )

  defp add_ana(deps) do
    AddMember.run(
      %{
        actor: Actor.system(),
        network: "acme",
        user_id: "user-ana",
        actor_id: "ana",
        kind: :person,
        roles: ["role:sales-lead"]
      },
      deps
    )
  end

  describe "network lifecycle (ADR-031)" do
    test "TN6 create, suspend, export and delete network: instance admin only; the admin cannot read claims" do
      deps = Deps.networks()

      # instance admin only
      for {use_case, input} <- [
            {CreateNetwork, %{id: "acme", name: "Acme"}},
            {SuspendNetwork, %{id: "acme"}},
            {ResumeNetwork, %{id: "acme"}},
            {ExportNetwork, %{id: "acme"}},
            {DeleteNetwork, %{id: "acme"}}
          ] do
        assert {:error, {:forbidden, "networks.network." <> _}} =
                 use_case.run(Map.put(input, :actor, member_user()), deps)
      end

      assert {:ok, %{id: "acme", status: "active"}} = create("acme", deps)
      assert :ok = add_ana(deps)

      assert {:ok, %{status: "suspended"}} =
               SuspendNetwork.run(%{actor: admin(), id: "acme"}, deps)

      assert {:ok, %{status: "active"}} = ResumeNetwork.run(%{actor: admin(), id: "acme"}, deps)

      assert {:ok, export} = ExportNetwork.run(%{actor: admin(), id: "acme"}, deps)
      assert export["areas"] == @areas

      assert export["actors"] == [
               %{"id" => "ana", "kind" => "person", "roles" => ["role:sales-lead"]}
             ]

      refute Map.has_key?(export, "claims")

      # the admin has no membership: it is no actor of the network, so it reads no claims
      assert {:error, :not_member} =
               ResolveMember.run(%{user_id: "admin-1", network: "acme"}, deps)

      assert {:ok, %{actor: %{id: "ana"}}} =
               ResolveMember.run(%{user_id: "user-ana", network: "acme"}, deps)

      assert {:ok, %{status: "deleted"}} = DeleteNetwork.run(%{actor: admin(), id: "acme"}, deps)

      # TN10: its settings and memberships go with it; the tombstone of the network stays
      assert deps.settings.search("acme") == nil
      assert deps.memberships.list("acme") == []

      assert deps.repository.search(Tejente.Networks.Networks.Domain.NetworkId.new!("acme")).status ==
               :deleted

      assert {:error, :not_member} =
               ResolveMember.run(%{user_id: "user-ana", network: "acme"}, deps)

      assert [%NetworkCreated{}, %NetworkSuspended{}, %NetworkResumed{}, %NetworkDeleted{}] =
               Tejente.EventBus.InMemory.published()
    end

    test "TN6 network ids are unique slugs and a deleted network cannot change" do
      deps = Deps.networks()
      assert {:error, {:invalid, _, :id}} = create("Acme Corp", deps)
      assert {:ok, _} = create("acme", deps)
      assert {:error, {:already_exists, _, "acme"}} = create("acme", deps)

      assert {:error, {:not_found, _, "globex"}} =
               SuspendNetwork.run(%{actor: admin(), id: "globex"}, deps)

      {:ok, _} = DeleteNetwork.run(%{actor: admin(), id: "acme"}, deps)

      assert {:error, {:network_deleted, "acme"}} =
               ResumeNetwork.run(%{actor: admin(), id: "acme"}, deps)

      assert {:error, {:network_deleted, "acme"}} = add_ana(deps)
    end
  end

  describe "memberships (ADR-032)" do
    test "ID1 a user acts in a network as one domain actor with domain roles" do
      deps = Deps.networks()
      {:ok, _} = create("acme", deps)
      {:ok, _} = create("globex", deps)
      :ok = add_ana(deps)

      assert {:ok, %{network: "acme", network_status: :active, actor: actor}} =
               ResolveMember.run(%{user_id: "user-ana", network: "acme"}, deps)

      assert actor == %{id: "ana", kind: :person, roles: ["role:sales-lead"]}
      # a membership of acme gives nothing in globex
      assert {:error, :not_member} =
               ResolveMember.run(%{user_id: "user-ana", network: "globex"}, deps)
    end

    test "ID1 memberships are unique and validated" do
      deps = Deps.networks()
      {:ok, _} = create("acme", deps)
      :ok = add_ana(deps)

      assert {:error, {:already_exists, _, "user-ana"}} = add_ana(deps)

      add = fn fields ->
        AddMember.run(
          Map.merge(
            %{
              actor: Actor.system(),
              network: "acme",
              user_id: "user-x",
              actor_id: "x",
              kind: :person,
              roles: []
            },
            fields
          ),
          deps
        )
      end

      assert {:error, {:already_exists, _, "ana"}} = add.(%{actor_id: "ana"})
      assert {:error, {:invalid, _, :actor_id}} = add.(%{actor_id: "role:sales-lead"})
      assert {:error, {:invalid, _, :roles}} = add.(%{roles: ["sales-lead"]})
      assert {:error, {:invalid, _, :kind}} = add.(%{kind: :robot})
      assert {:error, {:forbidden, _}} = add.(%{actor: member_user()})
    end
  end
end
