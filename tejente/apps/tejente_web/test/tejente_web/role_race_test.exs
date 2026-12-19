defmodule TejenteWeb.RoleRaceTest do
  # RP8: a change that overlaps an archive must not write the role back as active. Real connections.
  use ExUnit.Case, async: false

  alias Tejente.Networks.Roles.Application.UpdateRole
  alias Tejente.Networks.Roles.Infrastructure.Persistence.EctoRoleRepository, as: Roles
  alias Tejente.Networks.Shared.Infrastructure.Repo
  alias Tejente.Shared.Actor
  alias TejenteWeb.Test.McpHelpers

  setup_all do: McpHelpers.real_connections()

  test "RP8 an update waiting behind an archive is refused, and the role stays archived" do
    network = McpHelpers.create_network(McpHelpers.unique("race"))
    McpHelpers.member(network, "root", :person, [], nil, true)
    admin = Actor.user(McpHelpers.user_id_of(network, "root"), ~w(networks.role.manage))

    {:ok, update} =
      Repo.transaction(fn ->
        role = Roles.get_locked(network, "role:reader")
        :ok = Roles.update(%{role | state: :archived, archived_at: DateTime.utc_now()})

        update =
          Task.async(fn ->
            UpdateRole.run(%{
              actor: admin,
              network: network,
              role_id: "role:reader",
              name: "Readers"
            })
          end)

        # it waits for the archive to finish instead of acting on what it read before
        assert Task.yield(update, 300) == nil
        update
      end)

    assert {:error, {:role_archived, ["role:reader"]}} = Task.await(update)
    assert %{state: :archived, name: "Reader"} = Roles.get(network, "role:reader")
  end
end
