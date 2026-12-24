defmodule Tejente.Networks.OpenRegistrationTest do
  # OR1–OR6: the instance opens registration, and a stranger creates a network of their own.
  use ExUnit.Case, async: true

  alias Tejente.Networks.Memberships.Application.{
    AcceptInvitation,
    AddMember,
    CreateInvitation,
    ResendInvitation
  }

  alias Tejente.Networks.Networks.Application.{
    ChangeRegistration,
    CheckRegistration,
    CreateNetwork,
    DeleteNetwork,
    GetRegistration,
    GetStorageLimit,
    ListNetworks,
    OpenNetwork
  }

  alias Tejente.Networks.Settings.Application.{GetNetworkAiKey, LoadNetworkAiKey}

  alias Tejente.Networks.Test.{
    Deps,
    FixedClock,
    InMemoryPlatformAccounts,
    RegistrationConditions
  }

  alias Tejente.Shared.Actor

  @instance Actor.user("root", ~w(networks.registration.manage networks.network.create
                                  networks.network.delete networks.network.list))
  @ana Actor.user("u-ana", [])
  @secret "sk-or-v1-0123456789abcdef-wxyz"

  defp change(deps, changes, actor \\ @instance),
    do: ChangeRegistration.run(Map.merge(%{actor: actor, open: true}, changes), deps)

  defp opened(changes \\ %{}) do
    deps = Deps.networks()
    {:ok, _} = change(deps, changes)
    deps
  end

  defp create(deps, extra \\ %{}) do
    OpenNetwork.run(
      Map.merge(
        %{
          actor: @ana,
          id: "estudio",
          name: "Estudio",
          actor_id: "ana",
          member_name: "Ana",
          secret: @secret,
          test: fn _ -> :ok end
        },
        extra
      ),
      deps
    )
  end

  defp as(user), do: %{actor: Actor.user(user, []), id: "red-" <> user}

  defp invite(deps, network, name) do
    CreateInvitation.run(
      %{
        actor: @ana,
        network: network,
        email: "#{name}@example.com",
        actor_id: name,
        kind: :person,
        roles: ["role:member"]
      },
      deps
    )
  end

  describe "the storage of a network" do
    test "OR10 the networks born from registration have the limit of the instance, as it is now" do
      deps = opened()
      {:ok, _} = create(deps)
      {:ok, _} = CreateNetwork.run(%{actor: @instance, id: "nuestra", name: "Nuestra"}, deps)
      limit = &GetStorageLimit.run(%{actor: Actor.system(), network: &1}, deps)

      assert limit.("estudio") == {:ok, 200_000_000}
      assert limit.("nuestra") == {:ok, nil}
      assert limit.("ninguna") == {:ok, nil}
      assert limit.("_instance") == {:ok, nil}

      {:ok, _} = change(deps, %{storage_mb: 5})
      assert limit.("estudio") == {:ok, 5_000_000}

      assert {:error, {:forbidden, :system}} =
               GetStorageLimit.run(%{actor: @ana, network: "estudio"}, deps)
    end
  end

  describe "the setting of the instance" do
    test "OR1 registration is closed until the instance opens it" do
      deps = Deps.networks()
      assert {:ok, :closed} = CheckRegistration.run(%{}, deps)

      assert {:ok, %{open: false, max_networks: 50, invitations_per_day: 20, networks: 0}} =
               GetRegistration.run(%{actor: @instance}, deps)

      assert {:ok, %{open: true}} = change(deps, %{})
      assert {:ok, :open} = CheckRegistration.run(%{}, deps)
      assert {:ok, %{open: false}} = change(deps, %{open: false})
      assert {:ok, :closed} = CheckRegistration.run(%{}, deps)
    end

    test "OR1 only the instance account reads it and changes it" do
      deps = Deps.networks()

      for actor <- [@ana, Actor.user("op", ["ops.outbox.manage"]), Actor.anonymous()] do
        assert {:error, {:forbidden, "networks.registration.manage"}} = change(deps, %{}, actor)

        assert {:error, {:forbidden, "networks.registration.manage"}} =
                 GetRegistration.run(%{actor: actor}, deps)
      end
    end

    test "OR2 it cannot be opened while something is missing, and behaves as closed if it goes" do
      deps = Deps.networks()
      RegistrationConditions.missing([:mail, :legal])
      assert {:error, {:not_ready, [:mail, :legal]}} = change(deps, %{})
      assert {:ok, :closed} = CheckRegistration.run(%{}, deps)

      RegistrationConditions.missing([])
      assert {:ok, _} = change(deps, %{})

      RegistrationConditions.missing([:mail])
      assert {:ok, :closed} = CheckRegistration.run(%{}, deps)
      assert {:error, :registration_closed} = create(deps)

      assert {:ok, %{open: true, missing: [:mail]}} =
               GetRegistration.run(%{actor: @instance}, deps)

      # what is already open keeps taking other changes
      assert {:ok, %{max_networks: 3}} = change(deps, %{max_networks: 3})
    end

    test "OR1 the limits are whole numbers within reason" do
      deps = Deps.networks()

      for {field, value} <- [
            max_networks: 0,
            max_networks: 10_001,
            max_networks: "7",
            invitations_per_day: -1,
            invitations_per_day: 1_001,
            storage_mb: 0,
            storage_mb: 1_000_001
          ] do
        assert {:error, {:invalid, _, ^field}} = change(deps, %{field => value})
      end

      assert {:ok, :closed} = CheckRegistration.run(%{}, deps)
    end
  end

  describe "a network of whoever registers" do
    test "OR3 is born with its administrator, its key and the demand of it" do
      deps = opened()
      assert {:ok, %{id: "estudio", status: "active"}} = create(deps)

      assert [%{user_id: "u-ana", actor_id: "ana", name: "Ana", admin: true} = member] =
               deps.memberships.list("estudio")

      assert member.roles == ["role:admin"]

      assert {:ok, %{required?: true, key: %{last4: "wxyz"}}} =
               GetNetworkAiKey.run(%{actor: @ana, network: "estudio"}, deps)

      assert {:ok, {:ready, _}} =
               LoadNetworkAiKey.run(%{actor: Actor.system(), network: "estudio"}, deps)

      assert deps.settings.search("estudio")
      assert deps.roles.get("estudio", "role:member")

      assert {:ok, [%{id: "estudio", origin: :open}]} =
               ListNetworks.run(%{actor: @instance}, deps)

      refute inspect(deps.admin_log.list("estudio", %{limit: 50})) =~ @secret
    end

    test "OR3 a network of the instance keeps its origin" do
      deps = opened()
      {:ok, _} = CreateNetwork.run(%{actor: @instance, id: "taller", name: "Taller"}, deps)
      assert {:ok, [%{origin: :instance}]} = ListNetworks.run(%{actor: @instance}, deps)
    end

    test "OR3 the key is tested before anything is locked, and a refused one creates nothing" do
      deps = opened()

      test = fn secret ->
        assert secret.() == @secret
        {:error, {:key, :no_credit}}
      end

      assert {:error, {:test_failed, {:key, :no_credit}}} = create(deps, %{test: test})
      assert {:error, {:invalid, _, :secret}} = create(deps, %{secret: "short"})
      assert deps.repository.list() == []
      assert deps.memberships.list("estudio") == []
      assert deps.ai_keys.networks() == []
    end

    test "OR3 the values are judged before the key is tested" do
      deps = opened()
      never = fn _ -> flunk("tested") end
      {:ok, _} = CreateNetwork.run(%{actor: @instance, id: "taller", name: "Taller"}, deps)

      assert {:error, {:already_exists, _, "taller"}} = create(deps, %{id: "taller", test: never})
      assert {:error, {:invalid, _, :id}} = create(deps, %{id: "Con Espacio", test: never})
      assert {:error, {:invalid, _, :name}} = create(deps, %{name: " ", test: never})

      assert {:error, {:invalid, _, :member_name}} =
               create(deps, %{member_name: "a@b", test: never})

      assert :ok = OpenNetwork.check(%{actor: @ana, id: "estudio", name: "Estudio"}, deps)

      assert {:error, {:already_exists, _, _}} =
               OpenNetwork.check(%{actor: @ana, id: "taller", name: "Estudio"}, deps)
    end

    test "OR3 closed while the key was being tested, nothing is created" do
      deps = opened()

      test = fn _ ->
        {:ok, _} = change(deps, %{open: false})
        :ok
      end

      assert {:error, :registration_closed} = create(deps, %{test: test})
      assert deps.repository.list() == []
    end

    test "OR4 one per person, until it is deleted; a network of somebody else does not count" do
      deps = opened()
      assert {:ok, _} = create(deps)
      assert {:error, :already_has_network} = create(deps, %{id: "otra"})
      assert {:error, :already_has_network} = OpenNetwork.available(%{actor: @ana}, deps)

      {:ok, %{token: token}} = invite(deps, "estudio", "luis")
      {:ok, _} = AcceptInvitation.run(%{user_id: "u-luis", token: token}, deps)
      assert :ok = OpenNetwork.available(as("u-luis"), deps)
      assert {:ok, _} = create(deps, as("u-luis"))

      {:ok, _} = DeleteNetwork.run(%{actor: @instance, id: "estudio"}, deps)
      assert {:ok, _} = create(deps, %{id: "otra"})
    end

    test "OR4 past the maximum of the instance there is no room; deleted ones do not count" do
      deps = opened(%{max_networks: 1})
      {:ok, _} = CreateNetwork.run(%{actor: @instance, id: "taller", name: "Taller"}, deps)
      assert {:ok, _} = create(deps)
      assert {:error, :no_room} = create(deps, as("u-eva"))
      assert {:error, :no_room} = OpenNetwork.available(as("u-eva"), deps)
      assert {:ok, :full} = CheckRegistration.run(%{}, deps)
      {:ok, _} = DeleteNetwork.run(%{actor: @instance, id: "estudio"}, deps)
      assert {:ok, _} = create(deps, as("u-eva"))
    end

    test "OR5 only a signed-in person that is no platform account" do
      deps = opened()

      for actor <- [Actor.anonymous(), Actor.agent("k", "u-ana", []), Actor.system()] do
        assert {:error, {:forbidden, :user}} = create(deps, %{actor: actor})
      end

      InMemoryPlatformAccounts.mark("u-ana")
      assert {:error, :account_not_eligible} = create(deps)
      assert deps.repository.list() == []
    end
  end

  describe "the invitations of a day" do
    test "OR6 sending and resending count, for 24 hours, and past them they are refused" do
      deps = opened(%{invitations_per_day: 2})
      {:ok, _} = create(deps)
      assert {:ok, %{invitation: first}} = invite(deps, "estudio", "luis")

      resend = %{actor: @ana, network: "estudio", id: first.id}
      assert {:ok, _} = ResendInvitation.run(resend, deps)

      assert {:error, {:invitation_limit, 2}} = invite(deps, "estudio", "eva")
      assert {:error, {:invitation_limit, 2}} = ResendInvitation.run(resend, deps)
      assert [_] = deps.invitations.list("estudio")

      FixedClock.advance_days(1)
      assert {:ok, _} = invite(deps, "estudio", "eva")
    end

    test "OR6 a network of the instance has no such limit" do
      deps = opened(%{invitations_per_day: 0})
      {:ok, _} = CreateNetwork.run(%{actor: @instance, id: "taller", name: "Taller"}, deps)

      :ok =
        AddMember.run(
          %{
            actor: Actor.system(),
            network: "taller",
            user_id: "u-ana",
            actor_id: "ana",
            kind: :person,
            admin: true
          },
          deps
        )

      assert {:ok, _} = invite(deps, "taller", "luis")
    end
  end
end
