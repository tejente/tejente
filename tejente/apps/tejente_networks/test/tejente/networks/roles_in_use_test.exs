defmodule Tejente.Networks.RolesInUseTest do
  # AR9: the role catalog of the members screen (ADR-035 plan): what each role does in the areas.
  use ExUnit.Case, async: true

  alias Tejente.Networks.Memberships.Application.AddMember
  alias Tejente.Networks.Networks.Application.CreateNetwork
  alias Tejente.Networks.Settings.Application.RolesInUse
  alias Tejente.Networks.Test.Deps
  alias Tejente.Shared.Actor

  @instance Actor.user("root", ~w(networks.network.create networks.membership.invite_first_admin))
  @ana Actor.user("u-ana", [])

  @areas [
    %{
      "id" => "building",
      "owner" => "role:site-manager",
      "steward" => "role:quality",
      "policy" => %{
        "level" => "reviewed",
        "delegations" => [
          %{"to" => "role:editor", "actions" => ["renew"]},
          %{"to" => "role:editor", "actions" => ["archive"]},
          %{"to" => "agent:prices", "actions" => ["renew"]}
        ]
      }
    },
    %{
      "id" => "roofs",
      "parent" => "building",
      "owner" => "role:site-manager"
    }
  ]

  defp world do
    deps = Deps.networks()

    {:ok, _} =
      CreateNetwork.run(
        %{actor: @instance, id: "estudio", name: "Estudio", settings: %{areas: @areas}},
        deps
      )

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

  test "AR9 counts areas by owner, steward and delegation, once per area" do
    deps = world()

    assert {:ok, catalog} = RolesInUse.run(%{actor: @ana, network: "estudio"}, deps)

    assert catalog == [
             %{role: "role:editor", owned: 0, stewarded: 0, delegated: 1},
             %{role: "role:quality", owned: 0, stewarded: 1, delegated: 0},
             %{role: "role:site-manager", owned: 2, stewarded: 0, delegated: 0}
           ]
  end

  test "AR9 only an admin of that network may read the catalog" do
    deps = world()

    assert {:error, {:forbidden, :network_admin}} =
             RolesInUse.run(%{actor: Actor.user("nobody", []), network: "estudio"}, deps)
  end
end
