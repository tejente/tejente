defmodule Tejente.Networks.Postgres.RepositoriesTest do
  @moduledoc "B2: the Ecto adapters of the Networks ports, alone and under the lifecycle use cases."
  use Tejente.Networks.Test.DataCase, async: true

  alias Tejente.Networks.Memberships.Application.AddMember
  alias Tejente.Networks.Memberships.Domain.Membership

  alias Tejente.Networks.Memberships.Infrastructure.Persistence.EctoMembershipRepository,
    as: MemberRepo

  alias Tejente.Networks.Networks.Application.{
    CreateNetwork,
    DeleteNetwork,
    ExportNetwork,
    SuspendNetwork
  }

  alias Tejente.Networks.Networks.Domain.{Network, NetworkId}

  alias Tejente.Networks.Networks.Infrastructure.Persistence.EctoNetworkRepository,
    as: NetworkRepo

  alias Tejente.Networks.Settings.Application.UpdateNetworkProfile
  alias Tejente.Networks.Settings.Domain.Settings

  alias Tejente.Networks.Settings.Infrastructure.Persistence.EctoSettingsRepository,
    as: SettingsRepo

  alias Tejente.Shared.Actor

  @moduletag :postgres

  @areas [%{"id" => "sales", "owner" => "role:sales-lead", "policy" => %{"level" => "reviewed"}}]

  # `accounts` is not there: no account is a platform one
  defmodule NoPlatformAccounts do
    @behaviour Tejente.Networks.Memberships.Domain.PlatformAccounts
    @impl true
    def platform?(_user_id), do: false
  end

  defp deps do
    %{
      repository: NetworkRepo,
      memberships: MemberRepo,
      account_lock: Tejente.Networks.Memberships.Infrastructure.EctoAccountLock,
      platform_accounts: NoPlatformAccounts,
      invitations:
        Tejente.Networks.Memberships.Infrastructure.Persistence.EctoInvitationRepository,
      clock: Tejente.Shared.Clock,
      settings: SettingsRepo,
      mail_settings:
        Tejente.Networks.Settings.Infrastructure.Persistence.EctoMailSettingsRepository,
      expiries: Tejente.Networks.Networks.Infrastructure.Persistence.EctoExpiryRepository,
      ai_keys: Tejente.Networks.Settings.Infrastructure.Persistence.EctoAiKeyRepository,
      ai_credits: Tejente.Networks.Settings.Infrastructure.Persistence.EctoAiCreditRepository,
      admin_log: Tejente.Networks.AdminLog.Infrastructure.Persistence.EctoAdminLog,
      roles: Tejente.Networks.Roles.Infrastructure.Persistence.EctoRoleRepository,
      event_bus: Tejente.Networks.Shared.Infrastructure.Outbox,
      transaction: Tejente.Networks.Shared.Infrastructure.Transaction
    }
  end

  defp admin,
    do: Actor.user("admin-1", ~w(networks.network.create networks.network.suspend
          networks.network.export networks.network.delete networks.membership.invite_first_admin))

  defp saved_network(id \\ "acme") do
    {network, _events} = Network.create(NetworkId.new!(id), "Acme")
    :ok = NetworkRepo.save(network)
    network
  end

  test "WB22 the networks with an administrator, in one read" do
    for id <- ~w(uno dos), do: saved_network(id)

    for {network, user, admin} <- [
          {"uno", "u1", true},
          {"uno", "u2", true},
          {"dos", "u3", false}
        ] do
      {:ok, member} =
        Membership.new(%{
          user_id: user,
          network_id: network,
          actor_id: user,
          kind: :person,
          admin: admin
        })

      :ok = MemberRepo.save(member)
    end

    assert MemberRepo.networks_with_admin() == ["uno"]
  end

  test "TN6 a network is saved, found and updated by its id" do
    network = saved_network()
    assert NetworkRepo.search(network.id) == network
    assert NetworkRepo.search(NetworkId.new!("nope")) == nil

    {:ok, {suspended, _}} = Network.suspend(network)
    :ok = NetworkRepo.save(suspended)
    assert NetworkRepo.search(network.id).status == :suspended
  end

  test "ON19 the end of the onboarding is stored once, and no later save removes it" do
    network = saved_network()
    first = ~U[2026-01-02 03:04:05.000006Z]

    assert NetworkRepo.search(network.id).onboarding_ended_at == nil
    :ok = NetworkRepo.end_onboarding(network.id, first)
    :ok = NetworkRepo.end_onboarding(network.id, ~U[2026-02-02 00:00:00.000000Z])
    assert NetworkRepo.search(network.id).onboarding_ended_at == first

    # a save of what was read before the end
    {:ok, {suspended, _}} = Network.suspend(network)
    :ok = NetworkRepo.save(suspended)
    assert %{status: :suspended, onboarding_ended_at: ^first} = NetworkRepo.search(network.id)
  end

  test "TN6 settings come back as the network.json they were saved from" do
    saved_network()

    settings =
      Settings.new("acme", %{
        areas: @areas,
        llm: %{"model" => "x"},
        quotas: %{"claims" => 100},
        vault_prefix: "acme/"
      })

    assert SettingsRepo.search("acme") == nil
    :ok = SettingsRepo.save(settings)
    assert SettingsRepo.search("acme") == settings

    :ok = SettingsRepo.save(%{settings | quotas: %{"claims" => 5}})
    assert SettingsRepo.search("acme").quotas == %{"claims" => 5}
  end

  test "TN6 a member is found by user and by actor, once per network" do
    saved_network()

    {:ok, ana} =
      Membership.new(%{
        user_id: "u1",
        network_id: "acme",
        actor_id: "ana",
        kind: :person,
        roles: ["role:sales-lead"]
      })

    {:ok, bob} =
      Membership.new(%{user_id: "u2", network_id: "acme", actor_id: "bob", kind: :agent})

    :ok = MemberRepo.save(ana)
    :ok = MemberRepo.save(bob)

    # the database stamps the day the member joined
    assert %DateTime{} = MemberRepo.search("u1", "acme").joined_at
    assert %{MemberRepo.search("u1", "acme") | joined_at: nil} == ana
    assert %{MemberRepo.search_actor("acme", "bob") | joined_at: nil} == bob
    assert MemberRepo.search("u1", "globex") == nil
    assert Enum.map(MemberRepo.list("acme"), & &1.actor_id) == ["ana", "bob"]

    {:ok, again} =
      Membership.new(%{user_id: "u3", network_id: "acme", actor_id: "ana", kind: :person})

    assert {:error, {:already_exists, Membership, "ana"}} = MemberRepo.save(again)
  end

  test "OG4 the date a network was first stored is read, and a later save does not move it" do
    id = NetworkId.new!("acme")
    {network, _events} = Network.create(id, "Acme")
    assert NetworkRepo.created_at(id) == nil
    :ok = NetworkRepo.save(network)
    created = NetworkRepo.created_at(id)
    assert %DateTime{} = created

    :ok = NetworkRepo.save(%{network | name: "Acme again"})
    assert NetworkRepo.created_at(id) == created
  end

  test "ML5 the row of a network is read locked, inside a transaction" do
    id = Tejente.Networks.Networks.Domain.NetworkId.new!("acme")
    {network, _events} = Tejente.Networks.Networks.Domain.Network.create(id, "Acme")
    :ok = NetworkRepo.save(network)

    assert {:ok, %{status: :active}} =
             Tejente.Networks.Shared.Infrastructure.Transaction.run(fn ->
               {:ok, NetworkRepo.lock(id)}
             end)
  end

  test "TN6 the lifecycle use cases write rows and events in one transaction" do
    {:ok, created} =
      CreateNetwork.run(
        %{actor: admin(), id: "acme", name: "Acme", settings: %{areas: @areas}},
        deps()
      )

    assert created.status == "active"
    assert SettingsRepo.search("acme").areas == @areas

    :ok =
      AddMember.run(
        %{
          actor: Actor.system(),
          network: "acme",
          user_id: "u1",
          actor_id: "ana",
          kind: :person,
          roles: []
        },
        deps()
      )

    {:ok, exported} = ExportNetwork.run(%{actor: admin(), id: "acme"}, deps())
    assert exported["areas"] == @areas
    assert [%{"id" => "ana"}] = exported["actors"]

    {:ok, _} = SuspendNetwork.run(%{actor: admin(), id: "acme"}, deps())
    assert NetworkRepo.search(NetworkId.new!("acme")).status == :suspended
    {:ok, _} = DeleteNetwork.run(%{actor: admin(), id: "acme"}, deps())
    assert NetworkRepo.search(NetworkId.new!("acme")).status == :deleted
    assert SettingsRepo.search("acme") == nil
    assert MemberRepo.list("acme") == []

    %{rows: [[events]]} =
      Repo.query!(
        "SELECT count(*) FROM networks.domain_events WHERE name LIKE 'networks.network.%'"
      )

    assert events == 3
  end

  test "NS2 the description and the defaults are stored in place and cleared with nil" do
    saved_network()
    :ok = SettingsRepo.save(Settings.new("acme", %{areas: @areas}))

    assert %{description: nil, default_ttl: nil, expiry_warning: nil} =
             SettingsRepo.search("acme")

    :ok =
      SettingsRepo.update_network_settings("acme", %{
        description: "Obra civil",
        default_ttl: "never",
        escalation_deadline: "P3D"
      })

    assert %{
             description: "Obra civil",
             default_ttl: "never",
             escalation_deadline: "P3D",
             default_level: nil,
             areas: @areas
           } = SettingsRepo.search("acme")

    :ok = SettingsRepo.update_network_settings("acme", %{description: nil})
    assert %{description: nil, default_ttl: "never"} = SettingsRepo.search("acme")
  end

  test "NS1 a renamed network keeps its id and its new name is read back" do
    network = saved_network()
    {:ok, {renamed, [_event]}} = Network.rename(network, "Acme Group")
    :ok = NetworkRepo.save(renamed)
    assert %{name: "Acme Group", id: id} = NetworkRepo.search(network.id)
    assert id == network.id
  end

  test "NS1 a refused setting leaves the old name: name and settings commit together" do
    saved_network()

    :ok =
      AddMember.run(
        %{
          actor: Actor.system(),
          network: "acme",
          user_id: "u-ana",
          actor_id: "ana",
          kind: :person,
          roles: [],
          admin: true
        },
        deps()
      )

    ana = Actor.user("u-ana", [])
    input = %{actor: ana, network: "acme", name: "Acme Group"}

    assert {:error, {:invalid, _, :default_ttl}} =
             UpdateNetworkProfile.run(Map.put(input, :default_ttl, "bogus"), deps())

    assert NetworkRepo.search(NetworkId.new!("acme")).name == "Acme"

    assert {:ok, _} = UpdateNetworkProfile.run(Map.put(input, :default_ttl, "never"), deps())
    assert NetworkRepo.search(NetworkId.new!("acme")).name == "Acme Group"
  end

  test "MB1 the admin flag is stored, changed in place and read back, and a network is locked while it changes" do
    saved_network()

    ana = %Membership{
      user_id: "u1",
      network_id: "acme",
      actor_id: "ana",
      kind: :person,
      roles: ["role:a"],
      admin: true
    }

    luis = %Membership{
      user_id: "u2",
      network_id: "acme",
      actor_id: "luis",
      kind: :person,
      roles: []
    }

    :ok = MemberRepo.save(ana)
    :ok = MemberRepo.save(luis)

    assert %{admin: true} = MemberRepo.search("u1", "acme")
    assert %{admin: false} = MemberRepo.search("u2", "acme")

    assert :ok = MemberRepo.update(%{luis | admin: true, roles: ["role:b"], kind: :agent})
    assert %{admin: true, roles: ["role:b"], kind: :agent} = MemberRepo.search("u2", "acme")
    assert {:error, :not_found} = MemberRepo.update(%{luis | user_id: "nobody"})

    assert Enum.map(MemberRepo.list_locked("acme"), & &1.actor_id) == ["ana", "luis"]
  end

  test "IV1 invitations are stored with their hash only, found by it, updated, listed and purged with the network" do
    saved_network()

    deps =
      deps()
      |> Map.put(
        :invitations,
        Tejente.Networks.Memberships.Infrastructure.Persistence.EctoInvitationRepository
      )
      |> Map.put(:clock, Tejente.Shared.Clock)

    :ok =
      deps.roles.save(%Tejente.Networks.Roles.Domain.Role{
        network_id: "acme",
        id: "role:a",
        name: "A"
      })

    :ok =
      AddMember.run(
        %{
          actor: Actor.system(),
          network: "acme",
          user_id: "u1",
          actor_id: "ana",
          kind: :person,
          roles: [],
          admin: true
        },
        deps
      )

    ana = Actor.user("u1", [])

    {:ok, %{invitation: i, token: token}} =
      Tejente.Networks.Memberships.Application.CreateInvitation.run(
        %{
          actor: ana,
          network: "acme",
          email: "n@x.es",
          actor_id: "nuria",
          kind: :person,
          roles: ["role:a"],
          admin: true
        },
        deps
      )

    assert %{email: "n@x.es", admin: true, roles: ["role:a"], status: :pending} =
             deps.invitations.search_by_hash(
               Tejente.Networks.Memberships.Domain.Invitation.hash(token)
             )

    assert deps.invitations.search_by_hash("nope") == nil
    assert [%{id: id}] = deps.invitations.list("acme")
    assert id == i.id

    # two accepts of one token: one wins
    results =
      for user <- ["u2", "u3"],
          do:
            Tejente.Networks.Memberships.Application.AcceptInvitation.run(
              %{user_id: user, token: token},
              deps
            )

    assert [{:error, :invalid_invitation}, {:ok, %{actor_id: "nuria"}}] = Enum.sort(results)

    assert %{admin: true} =
             deps.memberships.search("u2", "acme") || deps.memberships.search("u3", "acme")

    # removing reserves the name in the database
    :ok =
      Tejente.Networks.Memberships.Application.RemoveMember.run(
        %{actor: ana, network: "acme", actor_id: "nuria"},
        deps
      )

    assert deps.memberships.actor_reserved?("acme", "nuria")
    refute deps.memberships.actor_reserved?("acme", "ana")

    :ok =
      deps.ai_credits.save(%Tejente.Networks.Settings.Domain.AiCredit{
        network_id: "acme",
        credit_usd: Decimal.new("1.00"),
        granted_at: DateTime.utc_now()
      })

    {:ok, _} =
      DeleteNetwork.run(
        %{actor: Actor.user("admin-1", ~w(networks.network.delete)), id: "acme"},
        deps
      )

    assert deps.ai_credits.get("acme") == nil
    assert deps.invitations.list("acme") == []
    refute deps.memberships.actor_reserved?("acme", "nuria")
  end
end
