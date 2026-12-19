defmodule TejenteWeb.MatrixAccessTest do
  # RP3, RP5, RP6: who sees and decides, read from the matrix, on a network of simulation made by the test.
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Shared.Infrastructure.ConfigAccessControl
  alias Tejente.Networks.Roles.Application.{CreateRole, UpdateRole}
  alias Tejente.Networks.Roles.Infrastructure.TemplateBackfill
  alias Tejente.Shared.Actor
  alias TejenteWeb.Composition
  alias TejenteWeb.Test.McpHelpers

  @areas [
    %{
      "id" => "internal",
      "owner" => "role:boss",
      "steward" => "role:qa",
      "policy" => %{
        "delegations" => [%{"to" => "bot", "actions" => ["renew"]}]
      }
    },
    %{
      "id" => "legal",
      "owner" => "role:boss",
      "steward" => "role:qa",
      "policy" => %{"defaultVisibility" => "role:lawyer"}
    },
    %{"id" => "child", "parent" => "legal", "owner" => "role:qa"},
    %{"id" => "web", "owner" => "role:boss", "policy" => %{"defaultVisibility" => "public"}}
  ]

  @members [
    {"boss", :person, ["role:boss"]},
    {"qa", :person, ["role:qa"]},
    {"lawyer", :person, ["role:lawyer"]},
    {"plain", :person, []},
    {"bot", :agent, ["role:lawyer"]},
    {"extern", :agent, ["role:boss"]},
    {"root", :person, []}
  ]

  setup do
    pids =
      for repo <- TejenteWeb.Test.repos(),
          do: Ecto.Adapters.SQL.Sandbox.start_owner!(repo, shared: true)

    on_exit(fn -> Enum.each(pids, &Ecto.Adapters.SQL.Sandbox.stop_owner/1) end)

    network = McpHelpers.create_network(McpHelpers.unique("matrix"), @areas)

    for {actor, kind, roles} <- @members,
        do: McpHelpers.member(network, actor, kind, roles, nil, actor == "root")

    %{network: network}
  end

  defp access(network) do
    {:ok, config, _} = Composition.load_config(network)
    scope = Composition.deps(network, config).scope
    {scope, config}
  end

  defp sees?({scope, config}, actor, area, visibility),
    do:
      ConfigAccessControl.can_see?(scope, config.actors[actor], %{
        area: area,
        context: [],
        visibility: visibility
      })

  defp decides?({scope, config}, actor, area, action),
    do: ConfigAccessControl.can_decide?(scope, config.actors[actor], area, action)

  # The rules as they were before the matrix (ADR-024/032), the reference of the equivalence.
  defp before_sees?(config, actor, area_id, visibility) do
    area = Enum.find(config.areas, &(&1.id == area_id))

    owner?(actor, area) or
      (allows?(actor, area.policy.default_visibility) and allows?(actor, visibility))
  end

  defp before_decides?(config, actor, area_id, action) do
    area = Enum.find(config.areas, &(&1.id == area_id))

    owner?(actor, area) or
      Enum.any?(area.policy.delegations, &(&1.to == actor.id and action in &1.actions))
  end

  defp owner?(actor, area), do: actor.kind == :person and area.owner in actor.roles
  defp allows?(_actor, "public"), do: true
  defp allows?(actor, "internal"), do: actor.kind == :person
  defp allows?(actor, role), do: role in actor.roles

  defp assert_as_before({_scope, config} = access) do
    for actor <- Map.values(config.actors),
        area <- config.areas,
        visibility <- ["public", "internal", "role:lawyer", "role:qa", "role:boss"] do
      assert sees?(access, actor.id, area.id, visibility) ==
               before_sees?(config, actor, area.id, visibility),
             "#{actor.id} sees #{visibility} in #{area.id}"
    end

    for actor <- Map.values(config.actors), area <- config.areas, action <- ~w(approve renew) do
      assert decides?(access, actor.id, area.id, action) ==
               before_decides?(config, actor, area.id, action),
             "#{actor.id} decides #{action} in #{area.id}"
    end
  end

  test "RP5 an untouched network lets see and decide exactly who could before", %{
    network: network
  } do
    # the template roles of existing networks, as the migration gives them: twice adds nothing
    TemplateBackfill.run()
    assert TemplateBackfill.run() == 0

    {_, config} = access = access(network)
    # the steward, a role audience, internal, public and a delegation are all in play
    assert_as_before(access)
    refute decides?(access, "qa", "internal", "approve")
    assert decides?(access, "bot", "internal", "renew")
    assert Enum.map(config.areas, & &1.steward) == ["role:qa", "role:qa", nil, nil]
  end

  defp admin(network),
    do: %{
      actor:
        Actor.user(
          McpHelpers.user_id_of(network, "root"),
          ~w(networks.role.manage networks.role.read networks.role.write)
        ),
      network: network
    }

  defp give(network, actor, role) do
    :ok =
      Tejente.Networks.Memberships.Application.UpdateMember.run(%{
        actor: admin(network).actor,
        network: network,
        actor_id: actor,
        add_roles: [role]
      })
      |> then(fn {:ok, _} -> :ok end)
  end

  test "RP6 a cell lets its role read the area, and decide with level decide, as people only", %{
    network: network
  } do
    {:ok, %{id: role}} =
      CreateRole.run(
        Map.merge(admin(network), %{
          name: "Auditor",
          matrix: [%{area: "legal", level: "read"}, %{area: "internal", level: "decide"}]
        })
      )

    give(network, "plain", role)
    give(network, "bot", role)
    access = access(network)

    for actor <- ["plain", "bot"] do
      assert sees?(access, actor, "legal", "role:lawyer")
      # the sub-area inherits the cell (RP13)
      assert sees?(access, actor, "child", "role:lawyer")
    end

    refute decides?(access, "plain", "legal", "approve")
    refute decides?(access, "plain", "child", "approve")
    assert decides?(access, "plain", "internal", "approve")
    refute decides?(access, "bot", "internal", "approve")
    # an audience the claim narrows to another role stays narrow for a reader
    refute sees?(access, "plain", "legal", "role:qa")
    assert sees?(access, "plain", "internal", "role:qa")
  end

  test "RP3 a discoverable or invisible area hides from who has no cell; open lets everyone", %{
    network: network
  } do
    set = fn visibility ->
      {:ok, _} =
        UpdateRole.run(
          Map.merge(admin(network), %{
            role_id: "role:reader",
            set: [%{area: "internal", visibility: visibility}]
          })
        )

      access(network)
    end

    for hidden <- ["discoverable", "invisible"] do
      access = set.(hidden)
      refute sees?(access, "plain", "internal", "internal")
      refute sees?(access, "bot", "internal", "internal")
      # who answers for it still does
      assert sees?(access, "boss", "internal", "internal")
    end

    access = set.("open")
    assert sees?(access, "plain", "internal", "internal")
    assert sees?(access, "bot", "internal", "internal")
    refute sees?(access, "bot", "internal", "role:qa")
    refute decides?(access, "plain", "internal", "approve")
  end
end
