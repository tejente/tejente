defmodule TejenteWeb.Mcp.SkillLifecycleToolsTest do
  # The `skill` tool as an MCP client uses it, over HTTP, for cut 3 (SK26-SK28): archive, reactivate, the
  # deadline of a required skill and what an agent declares about itself.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  @areas [%{"id" => "projects", "owner" => "role:partner", "policy" => %{"level" => "open"}}]
  @get %{"area" => "projects", "name" => "review-plans"}

  setup_all do
    real_connections()
    use_disk_vault()
    start_server()
  end

  setup %{port: port} do
    network = create_network(unique("sl"), @areas)

    tokens = %{
      "marta" => member(network, "marta", :person, ["role:partner"]),
      "pedro" => member(network, "pedro", :person, ["role:employee"]),
      "luis" => member(network, "luis", :person, ["role:employee"]),
      "legacy" =>
        member(network, "legacy", :person, ["role:employee"], [
          "knowledge.claim.read",
          "knowledge.skill.read"
        ])
    }

    call = fn who, tool, args -> call(port, Map.fetch!(tokens, who), network, tool, args) end
    {:ok, call: call, skill: fn who, args -> call.(who, "skill", args) end}
  end

  defp release(skill, call, version, content, extra \\ %{}, fields \\ %{}) do
    args =
      Map.merge(
        %{
          "action" => "publish",
          "requestId" => unique("req"),
          "area" => "projects",
          "name" => "review-plans",
          "version" => version,
          "file" => %{
            "name" => "p.zip",
            "mediaType" => "application/zip",
            "content" => Base.encode64(content)
          },
          "confirm" => true
        },
        fields
      )

    assert %{error?: false, body: %{"versionId" => id}} = skill.("pedro", args)

    assert %{error?: false, body: %{"results" => [%{"ok" => true}]}} =
             call.(
               "marta",
               "decide",
               Map.merge(
                 %{"requestId" => unique("d"), "ids" => [id], "action" => "approve"},
                 extra
               )
             )

    id
  end

  defp tomorrow, do: Date.utc_today() |> Date.add(2) |> Date.to_iso8601()

  test "SK26 archive and reactivate over MCP: the owner only, and the catalog follows", %{
    skill: skill,
    call: call
  } do
    release(skill, call, "1.0.0", "one")

    assert %{error?: true, body: %{"error" => %{"code" => "forbidden"}}} =
             skill.(
               "pedro",
               Map.merge(@get, %{"action" => "archive", "requestId" => unique("a")})
             )

    assert %{error?: false, body: %{"archived" => true}} =
             skill.(
               "marta",
               Map.merge(@get, %{
                 "action" => "archive",
                 "requestId" => unique("a"),
                 "reason" => "obsolete"
               })
             )

    assert %{body: %{"skills" => []}} = skill.("pedro", %{"action" => "list"})

    assert %{body: %{"skills" => [%{"name" => "review-plans", "archived" => true}]}} =
             skill.("marta", %{"action" => "list", "archived" => true})

    assert %{error?: true, body: %{"error" => %{"code" => "skill_archived"}}} =
             skill.("pedro", Map.merge(@get, %{"action" => "install"}))

    assert %{error?: true, body: %{"error" => %{"code" => "forbidden"}}} =
             skill.(
               "pedro",
               Map.merge(@get, %{"action" => "reactivate", "requestId" => unique("r")})
             )

    assert %{error?: false, body: %{"archived" => false, "offered" => %{"version" => "1.0.0"}}} =
             skill.(
               "marta",
               Map.merge(@get, %{"action" => "reactivate", "requestId" => unique("r")})
             )

    assert %{body: %{"skills" => [%{"latest" => %{"version" => "1.0.0"}}]}} =
             skill.("pedro", %{"action" => "list"})

    # a key from before the skill write capability cannot archive, and says which one is missing
    assert %{error?: true, body: %{"error" => %{"message" => m}}} =
             skill.(
               "legacy",
               Map.merge(@get, %{"action" => "archive", "requestId" => unique("a")})
             )

    assert m =~ "knowledge.skill.write"
  end

  test "SK27 the deadline goes with decide and comes back camel cased in list and get", %{
    skill: skill,
    call: call
  } do
    deadline = tomorrow()
    release(skill, call, "1.0.0", "one", %{"level" => "required", "deadline" => deadline})

    assert %{body: %{"skills" => [%{"latest" => %{"deadline" => ^deadline}}]}} =
             skill.("pedro", %{"action" => "list"})

    assert %{body: %{"latest" => %{"deadline" => ^deadline}}} =
             skill.("pedro", Map.put(@get, "action", "get"))

    # on an optional skill a deadline is refused, and the version stays pending
    %{body: %{"versionId" => id}} =
      skill.("pedro", %{
        "action" => "publish",
        "requestId" => unique("r"),
        "area" => "projects",
        "name" => "other-skill",
        "version" => "1.0.0",
        "text" => "# other",
        "confirm" => true
      })

    assert %{
             error?: false,
             body: %{"results" => [%{"ok" => false, "error" => %{"code" => code}}]}
           } =
             call.("marta", "decide", %{
               "requestId" => unique("d"),
               "ids" => [id],
               "action" => "approve",
               "deadline" => deadline
             })

    assert code == "deadline_not_allowed"
  end

  test "SK28 compatibility and the agent's declaration: what it lacks is not offered", %{
    skill: skill,
    call: call
  } do
    release(skill, call, "1.0.0", "one")

    release(skill, call, "2.0.0", "two", %{}, %{
      "compatibility" => %{"requires" => ["python3"], "agents" => ["claude-code"]}
    })

    assert %{body: %{"skills" => [%{"latest" => %{"version" => "1.0.0"}}]}} =
             skill.("luis", %{"action" => "list"})

    declared = %{"kind" => "claude-code", "has" => ["python3", "bash"]}

    assert %{
             body: %{
               "skills" => [
                 %{"latest" => %{"version" => "2.0.0", "compatibility" => compat}}
               ]
             }
           } = skill.("luis", %{"action" => "list", "agent" => declared})

    assert compat == %{"agents" => ["claude-code"], "requires" => ["python3"]}

    assert %{error?: false, body: %{"version" => "2.0.0"}} =
             skill.("luis", Map.merge(@get, %{"action" => "install", "agent" => declared}))

    # a declaration that is not the shape of the schema is refused before it reaches the library
    assert %{error?: true} =
             skill.(
               "luis",
               Map.merge(@get, %{"action" => "install", "agent" => %{"has" => "bash"}})
             )
  end
end
