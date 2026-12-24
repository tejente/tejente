defmodule Tejente.Networks.NetworkSettingsTest do
  # NS1, NS2: the admin renames and describes the network and fixes its defaults.
  use ExUnit.Case, async: true

  alias Tejente.Networks.Memberships.Application.{AddMember, ListMyNetworks}
  alias Tejente.Networks.Networks.Application.CreateNetwork

  alias Tejente.Networks.Settings.Application.{
    GetNetworkSettings,
    RenameNetwork,
    UpdateNetworkProfile,
    UpdateNetworkSettings
  }

  alias Tejente.Networks.Settings.Domain.NetworkDefaults
  alias Tejente.Networks.Test.Deps
  alias Tejente.NetworksContracts.{NetworkRenamed, NetworkSettingsChanged}
  alias Tejente.Shared.Actor

  @instance Actor.user("root", ~w(networks.network.create networks.membership.invite_first_admin))
  @areas [%{"id" => "sales", "owner" => "role:lead", "policy" => %{"level" => "reviewed"}}]

  defp world do
    deps = Deps.networks()

    {:ok, _} =
      CreateNetwork.run(
        %{actor: @instance, id: "estudio", name: "Estudio", settings: %{areas: @areas}},
        deps
      )

    for {user, actor, admin} <- [{"u-ana", "ana", true}, {"u-luis", "luis", false}] do
      :ok =
        AddMember.run(
          %{
            actor: Actor.system(),
            network: "estudio",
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

  defp user(id), do: Actor.user(id, [])
  defp ana, do: user("u-ana")
  defp luis, do: user("u-luis")
  defp input(extra, actor \\ ana()), do: Map.merge(%{actor: actor, network: "estudio"}, extra)

  describe "profile" do
    test "NS1 the name and the settings are saved in one use case; a non-admin changes neither" do
      deps = world()

      assert {:ok, %{name: "Nuevo", description: "Obra"}} =
               UpdateNetworkProfile.run(input(%{name: "Nuevo", description: "Obra"}), deps)

      assert {:error, {:forbidden, _}} =
               UpdateNetworkProfile.run(input(%{name: "Otro", description: "X"}, luis()), deps)

      assert {:ok, %{name: "Nuevo"}} = GetNetworkSettings.run(input(%{}), deps)
    end
  end

  describe "rename" do
    test "NS1 the admin renames the network, its id stays and the event carries ids only" do
      deps = world()

      assert {:ok, %{id: "estudio", name: "Estudio de obra"}} =
               RenameNetwork.run(input(%{name: "  Estudio de obra "}), deps)

      assert {:ok, [%{name: "Estudio de obra", id: "estudio"}]} =
               ListMyNetworks.run("u-ana", deps)

      assert %NetworkRenamed{network_id: "estudio"} in Tejente.EventBus.InMemory.published()
    end

    test "NS1 a member who is not admin cannot rename and a blank name is refused" do
      deps = world()

      assert {:error, {:forbidden, :network_admin}} =
               RenameNetwork.run(input(%{name: "Otro"}, luis()), deps)

      assert {:error, {:invalid, _, :name}} = RenameNetwork.run(input(%{name: "   "}), deps)
      assert {:ok, [%{name: "Estudio"}]} = ListMyNetworks.run("u-ana", deps)
    end
  end

  describe "settings" do
    test "NS1 the admin describes the network; a member who is not admin is refused" do
      deps = world()

      assert {:ok, %{description: "Lo que sabe el estudio."}} =
               UpdateNetworkSettings.run(input(%{description: " Lo que sabe el estudio. "}), deps)

      assert {:ok, %{description: "Lo que sabe el estudio."}} =
               GetNetworkSettings.run(input(%{}), deps)

      assert {:error, {:forbidden, :network_admin}} =
               UpdateNetworkSettings.run(input(%{description: "x"}, luis()), deps)

      assert {:error, {:forbidden, :network_admin}} =
               GetNetworkSettings.run(input(%{}, luis()), deps)

      too_long = String.duplicate("a", 1001)

      assert {:error, {:invalid, _, :description}} =
               UpdateNetworkSettings.run(input(%{description: too_long}), deps)

      assert %NetworkSettingsChanged{network_id: "estudio"} in Tejente.EventBus.InMemory.published()
    end

    test "NS1 the description shows in the list of the person's networks" do
      deps = world()
      {:ok, _} = UpdateNetworkSettings.run(input(%{description: "Obra civil"}), deps)
      assert {:ok, [%{description: "Obra civil"}]} = ListMyNetworks.run("u-luis", deps)
    end

    test "NS2 the defaults are stored, read back with the counts, and a value never set stays unset" do
      deps = world()

      assert {:ok, %{default_ttl: nil, default_level: nil, escalation_deadline: nil}} =
               GetNetworkSettings.run(input(%{}), deps)

      assert {:ok, %{default_ttl: "never", default_level: "open", escalation_deadline: "P3D"}} =
               UpdateNetworkSettings.run(
                 input(%{
                   default_ttl: "never",
                   default_level: "open",
                   escalation_deadline: "P3D"
                 }),
                 deps
               )

      assert {:ok,
              %{
                name: "Estudio",
                status: :active,
                members: 2,
                areas: 1,
                default_ttl: "never",
                default_level: "open",
                escalation_deadline: "P3D",
                expiry_warning: nil
              }} = GetNetworkSettings.run(input(%{}), deps)

      # a field not named keeps its value; nil clears it
      assert {:ok, %{default_ttl: "P1Y", default_level: "open"}} =
               UpdateNetworkSettings.run(
                 input(%{default_ttl: "P1Y", expiry_warning: "P30D"}),
                 deps
               )

      assert {:ok, %{default_level: nil, expiry_warning: "P30D"}} =
               UpdateNetworkSettings.run(input(%{default_level: nil}), deps)
    end

    test "NS2 values outside the offered lists are refused and nothing is saved" do
      deps = world()

      for {field, value} <- [
            default_ttl: "P3M",
            default_level: "wild",
            escalation_deadline: "P4D",
            expiry_warning: "P60D"
          ] do
        assert {:error, {:invalid, _, ^field}} =
                 UpdateNetworkSettings.run(input(%{field => value}), deps)
      end

      assert {:ok, %{default_ttl: nil, expiry_warning: nil}} =
               GetNetworkSettings.run(input(%{}), deps)
    end

    test "PT38 the threshold of the pointer suggestions has no screen: above 0 and up to 1, nil clears" do
      deps = world()

      assert {:ok, _} =
               UpdateNetworkSettings.run(input(%{pointer_suggestion_threshold: 0.9}), deps)

      settings = deps.settings.search("estudio")
      assert settings.pointer_suggestion_threshold == 0.9
      assert NetworkDefaults.config(settings)["pointerSuggestionThreshold"] == 0.9

      for value <- [0, 1.5, "0.5"] do
        assert {:error, {:invalid, _, :pointer_suggestion_threshold}} =
                 UpdateNetworkSettings.run(input(%{pointer_suggestion_threshold: value}), deps)
      end

      assert {:ok, _} =
               UpdateNetworkSettings.run(input(%{pointer_suggestion_threshold: nil}), deps)

      assert NetworkDefaults.config(deps.settings.search("estudio")) == %{}
    end

    test "NS2 settings do not touch the areas that exist" do
      deps = world()
      before = deps.settings.search("estudio").areas

      {:ok, _} =
        UpdateNetworkSettings.run(input(%{default_ttl: "P2Y", default_level: "protected"}), deps)

      assert deps.settings.search("estudio").areas == before
    end
  end
end
