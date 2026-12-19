defmodule TejenteWeb.Mcp.MembersDirectoryTest do
  # MB5..MB7 (ADR-044): who is in the network, by name; e-mails only if the network says so.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  @manage ~w(networks.member.manage networks.member.read knowledge.claim.read)
  @read ~w(networks.member.read knowledge.claim.read)

  setup_all do
    real_connections()
    start_server()
  end

  setup %{port: port} do
    network = create_network(unique("dir"), areas())

    tokens = %{
      "admin" => member(network, "root", :person, ["role:owner"], @manage, true),
      "ana" => member(network, "ana", :person, ["role:manager"], @read),
      "blind" => member(network, "luis", :person, [], ["knowledge.claim.read"])
    }

    call = fn who, name, args -> call(port, Map.fetch!(tokens, who), network, name, args) end
    {:ok, call: call, network: network}
  end

  defp members(call, who) do
    %{error?: false, body: %{"members" => members}} = call.(who, "member", %{"action" => "list"})
    Map.new(members, &{&1["actorId"], &1})
  end

  test "MB6 a member with the capability lists the members, without e-mails", %{call: call} do
    listed = members(call, "ana")

    assert Enum.sort(Map.keys(listed)) == ["ana", "luis", "root"]
    assert %{"name" => "ana", "kind" => "person", "roles" => ["role:manager"]} = listed["ana"]
    refute Enum.any?(Map.values(listed), &Map.has_key?(&1, "email"))
    refute Enum.any?(Map.values(listed), &Map.has_key?(&1, "userId"))

    assert %{error?: true, body: %{"error" => %{"message" => message}}} =
             call.("blind", "member", %{"action" => "list"})

    assert message =~ "networks.member.read"
  end

  test "MB5 an admin names a member; the name is unique and the actor id stays", %{call: call} do
    assert %{error?: false} =
             call.("admin", "member", %{
               "action" => "update",
               "actorId" => "root",
               "name" => "Ricardo"
             })

    assert %{"name" => "Ricardo", "actorId" => "root"} = members(call, "ana")["root"]

    for taken <- ["ricardo", "LUIS"] do
      assert %{error?: true, body: %{"error" => %{"code" => "name_taken"}}} =
               call.("admin", "member", %{
                 "action" => "update",
                 "actorId" => "ana",
                 "name" => taken
               })
    end

    for bad <- ["ana@x.es", "role:boss"] do
      assert %{error?: true, body: %{"error" => %{"code" => "invalid_name"}}} =
               call.("admin", "member", %{
                 "action" => "update",
                 "actorId" => "ana",
                 "name" => bad
               })
    end

    # a blank name goes back to the actor id
    call.("admin", "member", %{"action" => "update", "actorId" => "root", "name" => ""})
    assert %{"name" => "root"} = members(call, "ana")["root"]
  end

  test "MB7 e-mails appear only after an admin turns them on", %{call: call} do
    assert %{error?: true} =
             call.("ana", "member", %{"action" => "settings", "showMemberEmails" => true})

    assert %{error?: false, body: %{"showMemberEmails" => true, "emailDocumentNotices" => false}} =
             call.("admin", "member", %{
               "action" => "settings",
               "showMemberEmails" => true
             })

    assert Enum.all?(Map.values(members(call, "ana")), &(&1["email"] =~ "@"))

    call.("admin", "member", %{"action" => "settings", "showMemberEmails" => false})
    refute Enum.any?(Map.values(members(call, "ana")), &Map.has_key?(&1, "email"))
  end

  test "AU12 the list names the agents each member offers", %{call: call, network: network} do
    assert %{"agents" => []} = members(call, "ana")["root"]

    user = user_id_of(network, "root")

    actor =
      Tejente.Shared.Actor.user(
        user,
        Tejente.Knowledge.Shared.Application.Permissions.permissions()
      )

    {:ok, [key | _]} =
      Tejente.Accounts.ApiKeys.Application.ListApiKeys.run(%{actor: actor, network: network})

    :ok =
      Tejente.Accounts.ApiKeys.Application.UpdateApiKey.run(%{
        actor: actor,
        id: key.id,
        name: "claude-code",
        available_for_handoffs: true
      })

    assert %{"agents" => ["claude-code"]} = members(call, "ana")["root"]
  end
end
