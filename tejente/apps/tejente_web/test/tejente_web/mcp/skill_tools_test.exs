defmodule TejenteWeb.Mcp.SkillToolsTest do
  # The `skill` tool as an MCP client uses it, over HTTP (ADR-058, SK3–SK12).
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  alias Tejente.Accounts.ApiKeys.Application.CreateApiKey
  alias Tejente.Networks.Memberships.Application.SetNetworkAdmin
  alias TejenteWeb.ApiKeyProfiles

  @areas [
    %{"id" => "projects", "owner" => "role:partner", "policy" => %{"level" => "open"}},
    %{
      "id" => "secret",
      "owner" => "role:partner",
      "policy" => %{"level" => "open", "defaultVisibility" => "role:partner"}
    }
  ]

  @zip "PK-fake-zip-with-scripts"

  setup_all do
    real_connections()
    use_disk_vault()
    start_server()
  end

  setup %{port: port} do
    network = create_network(unique("sk"), @areas)

    tokens = %{
      "marta" => member(network, "marta", :person, ["role:partner"]),
      "pedro" => member(network, "pedro", :person, ["role:employee"]),
      "luis" => member(network, "luis", :person, ["role:employee"]),
      # a key from before the skill capabilities existed: it holds what it held
      "legacy" =>
        member(network, "legacy", :person, ["role:employee"], [
          "knowledge.claim.read",
          "knowledge.claim.propose"
        ]),
      "reader" =>
        member(network, "reader", :person, ["role:employee"], [
          "knowledge.skill.read",
          "knowledge.claim.read"
        ])
    }

    call = fn who, tool, args -> call(port, Map.fetch!(tokens, who), network, tool, args) end
    skill = fn who, args -> call.(who, "skill", args) end
    {:ok, call: call, skill: skill, network: network, tokens: tokens, port: port}
  end

  defp publish(skill, who, fields \\ %{}) do
    args =
      Map.merge(
        %{
          "action" => "publish",
          "requestId" => unique("req"),
          "area" => "projects",
          "name" => "review-plans",
          "version" => "1.0.0",
          "notes" => "First one",
          "file" => %{
            "name" => "review-plans.zip",
            "mediaType" => "application/zip",
            "content" => Base.encode64(@zip)
          },
          "confirm" => true
        },
        fields
      )

    skill.(who, Map.reject(args, fn {_key, value} -> is_nil(value) end))
  end

  defp decide(call, who, id, action, extra \\ %{}) do
    call.(
      who,
      "decide",
      Map.merge(%{"requestId" => unique("d"), "ids" => [id], "action" => action}, extra)
    )
  end

  @get %{"action" => "get", "area" => "projects", "name" => "review-plans"}

  # the skill of the network is born by itself from SPRINT-066; until then it is stored by hand
  defp seed_system_skill(network, name) do
    alias Tejente.Knowledge.Skills.Domain.{Skill, SkillVersion}
    d = TejenteWeb.Test.WebHelpers.deps(network)
    at = DateTime.utc_now()

    {:ok, skill} =
      Skill.system(%{id: d.ids.next(d.scope, "skill"), name: name, by: "system", at: at})

    {:ok, version} =
      SkillVersion.system_version(%{
        id: d.ids.next(d.scope, "skillv"),
        skill_id: skill.id,
        version: "1.0.0",
        notes: "Core",
        text: "# The network\n",
        by: "system",
        at: at
      })

    d.uow.in_area(d.scope, skill.area, fn tx ->
      :ok = d.skills.save(tx, skill)
      :ok = d.skills.save_version(tx, version)
    end)

    skill
  end

  test "SS1 an agent lists the network skill and gets and installs it by its name alone", %{
    skill: skill,
    network: network
  } do
    seed_system_skill(network, "#{network}-net")
    name = "#{network}-net"

    assert %{error?: false, body: %{"skills" => [listed]}} =
             skill.("reader", %{"action" => "list"})

    assert %{"name" => ^name, "kind" => "system", "latest" => %{"version" => "1.0.0"}} = listed
    refute Map.has_key?(listed, "area")

    assert %{error?: false, body: %{"kind" => "system"}} =
             skill.("reader", %{"action" => "get", "name" => name})

    assert %{error?: false, body: %{"package" => %{"content" => content}}} =
             skill.("reader", %{"action" => "install", "name" => name})

    assert Base.decode64!(content) == "# The network\n"
  end

  test "SS3 over MCP only the key of a network admin archives it", %{
    skill: skill,
    network: network,
    port: port
  } do
    system = seed_system_skill(network, "#{network}-net")
    boss = member(network, "boss", :person, [], nil, true)

    archive = fn ->
      %{"action" => "archive", "requestId" => unique("req"), "id" => system.id}
    end

    assert %{error?: true, body: %{"error" => %{"code" => "forbidden"}}} =
             skill.("marta", archive.())

    assert %{error?: false, body: %{"archived" => true}} =
             call(port, boss, network, "skill", archive.())
  end

  describe "network skill setup (SPRINT-067)" do
    # the network with the skill it is born with, and an admin of it
    setup %{port: port, network: network} do
      :ok = TejenteWeb.NetworkSkill.ensure(network)
      boss = member(network, "boss", :person, [], nil, true)
      admin = fn args -> call(port, boss, network, "skill", args) end
      {:ok, admin: admin, name: "#{network}-net"}
    end

    defp update_args(extra \\ %{}),
      do:
        Map.merge(
          %{
            "action" => "setup-update",
            "requestId" => unique("req"),
            "houseRules" => "- Ask before you delete.",
            "confirm" => true
          },
          extra
        )

    defp code(%{error?: true, body: %{"error" => %{"code" => code}}}), do: code

    test "SS12 an agent key that sees no area gets the package with no argument and reports 1.0.0",
         %{port: port} do
      secret = Enum.filter(@areas, &(&1["id"] == "secret"))
      network = create_network(unique("sk"), secret)
      :ok = TejenteWeb.NetworkSkill.ensure(network)
      agent = member(network, "bot", :agent, [])
      skill = &call(port, agent, network, "skill", &1)

      assert %{error?: false, body: %{"version" => "1.0.0"} = body} =
               skill.(%{"action" => "setup"})

      assert %{"sha256" => sha, "package" => %{"content" => content}, "report" => report} = body
      assert sha(Base.decode64!(content)) == sha
      assert body["suggestedLine"] =~ "#{network}-net"

      assert %{error?: false, body: %{"state" => "installed", "version" => "1.0.0"}} =
               skill.(report)
    end

    test "SS13 the key of an admin changes the house rules; a boot keeps them", %{
      admin: admin,
      skill: skill,
      network: network
    } do
      assert %{error?: false, body: %{"version" => "1.0.1", "published" => true}} =
               admin.(update_args())

      :ok = TejenteWeb.NetworkSkill.ensure(network)

      assert %{error?: false, body: %{"version" => "1.0.1", "package" => %{"content" => c}}} =
               skill.("reader", %{"action" => "setup"})

      assert Base.decode64!(c) =~ "## House rules\n\n- Ask before you delete."
    end

    test "SS14 a member who is not an admin, and an admin's key without the permission, are refused",
         %{admin: admin, skill: skill, network: network, port: port, name: name} do
      assert code(skill.("marta", update_args())) == "forbidden"

      plain =
        member(
          network,
          "chief",
          :person,
          [],
          ["knowledge.skill.read", "knowledge.skill.write"],
          true
        )

      refused = call(port, plain, network, "skill", update_args())
      assert code(refused) == "forbidden"
      assert refused.body["error"]["message"] =~ "knowledge.skill.govern"

      assert %{body: %{"versions" => [_only]}} =
               admin.(%{"action" => "get", "name" => name})
    end

    test "SS14 an admin of the network with no account role adds the permission to a custom key",
         %{network: network, port: port} do
      user = TejenteWeb.Test.AuthHelpers.create_user()
      add_member(network, user, "owner", [], true)

      assert {:ok, %{token: token}} = create_key(user, network, admin_of: network)

      assert %{error?: false, body: %{"version" => "1.0.1", "published" => true}} =
               call(port, token, network, "skill", update_args())

      # a full key follows the roles of its owner, and this one has none
      {:ok, %{token: full}} = create_key(user, network, full: true, admin_of: network)

      assert code(call(port, full, network, "skill", update_args())) == "forbidden"

      # demoted: the key keeps the permission and the use case refuses it
      second = TejenteWeb.Test.AuthHelpers.create_user()
      add_member(network, second, "second", [], true)

      {:ok, _} =
        SetNetworkAdmin.run(%{
          actor: second.actor,
          network: network,
          actor_id: "owner",
          admin: false
        })

      refused =
        call(port, token, network, "skill", update_args(%{"houseRules" => "- Other rules."}))

      assert code(refused) == "forbidden"
    end

    test "SS14 a member who is not an admin of the network cannot add it to a key",
         %{network: network} do
      user = TejenteWeb.Test.AuthHelpers.create_user()
      add_member(network, user, "plain", [])

      assert {:error, {:permissions_not_held, ["knowledge.skill.govern"]}} =
               create_key(user, network, [])

      # administering another network does not count
      assert {:error, {:permissions_not_held, _}} =
               create_key(user, network, admin_of: "other-network")
    end

    defp create_key(user, network, extra) do
      %{
        id: Ecto.UUID.generate(),
        name: unique("agent"),
        permissions: ["knowledge.skill.read", "knowledge.skill.govern"],
        network: network,
        actor: user.actor
      }
      |> Map.merge(Map.new(extra))
      |> CreateApiKey.run()
    end

    test "SS15 without confirm or with a secret nothing is written", %{admin: admin, name: name} do
      assert code(admin.(update_args(%{"confirm" => false}))) == "confirmation_required"

      assert code(admin.(update_args(%{"houseRules" => "password: hunter2hunter2"}))) ==
               "secret_detected"

      assert %{body: %{"versions" => [_only]}} = admin.(%{"action" => "get", "name" => name})
    end

    test "SS16 a repeated requestId creates one version; retiring it offers the previous one", %{
      admin: admin,
      name: name,
      network: network
    } do
      args = update_args()
      assert %{error?: false, body: first} = admin.(args)
      assert %{error?: false, body: ^first} = admin.(args)

      assert %{body: %{"versions" => [_, _]}} = admin.(%{"action" => "get", "name" => name})

      assert %{error?: false, body: %{"offered" => %{"version" => "1.0.0"}}} =
               admin.(%{
                 "action" => "retire",
                 "requestId" => unique("req"),
                 "name" => name,
                 "version" => "1.0.1",
                 "reason" => "Wrong rules"
               })

      :ok = TejenteWeb.NetworkSkill.ensure(network)

      assert %{body: %{"version" => "1.0.0"}} = admin.(%{"action" => "setup"})
    end

    test "SS18 declined is recorded and returns no package", %{skill: skill, name: name} do
      assert %{error?: false, body: body} =
               skill.("reader", %{"action" => "setup", "declined" => true})

      assert %{"declined" => true, "name" => ^name} = body
      refute Map.has_key?(body, "package")
    end
  end

  test "SK3 publish leaves a pending version and no official one; without confirm: true it says why",
       %{
         skill: skill
       } do
    assert %{
             error?: false,
             body: %{
               "state" => "pending",
               "version" => "1.0.0",
               "versionId" => "skillv_" <> _,
               "sha256" => "sha256:" <> _
             }
           } = publish(skill, "pedro")

    # nobody is offered it
    assert %{error?: false, body: %{"skills" => []}} = skill.("luis", %{"action" => "list"})

    # without confirm: true (false, or not sent) it is refused with an error that says so
    for confirm <- [false, nil] do
      assert %{
               error?: true,
               body: %{"error" => %{"code" => "confirmation_required", "message" => message}}
             } = publish(skill, "pedro", %{"version" => "1.0.1", "confirm" => confirm})

      assert message =~ "confirm: true"
    end

    assert %{body: %{"skills" => [%{"awaiting" => [_only]}]}} =
             skill.("pedro", %{"action" => "list"})
  end

  test "SK4 a greater version enters, an equal or lower one is refused", %{skill: skill} do
    assert %{error?: false} = publish(skill, "pedro", %{"version" => "1.2.0"})

    for version <- ["1.2.0", "1.1.9"] do
      assert %{error?: true, body: %{"error" => %{"code" => "version_not_greater"}}} =
               publish(skill, "pedro", %{"version" => version})
    end

    assert %{error?: true, body: %{"error" => %{"code" => "invalid_version"}}} =
             publish(skill, "pedro", %{"version" => "1.3"})

    assert %{error?: false} = publish(skill, "pedro", %{"version" => "1.3.0"})
  end

  test "SK5 the owner approves with decide and the version is approved; rejecting leaves it rejected; others are refused",
       %{skill: skill, call: call} do
    %{body: %{"versionId" => v1}} = publish(skill, "pedro")
    %{body: %{"versionId" => v2}} = publish(skill, "pedro", %{"version" => "1.1.0"})

    # who cannot decide in the area gets the permission error, nothing changes
    assert %{
             error?: false,
             body: %{"results" => [%{"ok" => false, "error" => %{"code" => "forbidden"}}]}
           } =
             decide(call, "luis", v1, "approve")

    assert %{error?: false, body: %{"results" => [%{"ok" => true}]}} =
             decide(call, "marta", v1, "approve")

    assert %{
             error?: false,
             body: %{"results" => [%{"ok" => false, "error" => %{"code" => "reason_required"}}]}
           } =
             decide(call, "marta", v2, "reject")

    assert %{error?: false, body: %{"results" => [%{"ok" => true}]}} =
             decide(call, "marta", v2, "reject", %{"reason" => "falta el script de pruebas"})

    assert %{error?: false, body: skill_view} = skill.("luis", @get)
    assert %{"latest" => %{"version" => "1.0.0", "state" => "approved"}} = skill_view
    # a rejected version is not shown to a reader who does not review it
    assert ["1.0.0"] = Enum.map(skill_view["versions"], & &1["version"])

    assert %{body: %{"state" => "rejected", "reason" => "falta el script de pruebas"}} =
             skill.("pedro", Map.put(@get, "version", "1.1.0"))
  end

  test "SK6 a skill of an area the reader cannot see answers like one that does not exist", %{
    skill: skill,
    call: call
  } do
    %{body: %{"versionId" => id, "skillId" => skill_id}} =
      publish(skill, "marta", %{"area" => "secret"})

    assert %{body: %{"results" => [%{"ok" => true}]}} = decide(call, "marta", id, "approve")

    assert %{error?: false, body: %{"skills" => [%{"name" => "review-plans"}]}} =
             skill.("marta", %{"action" => "list"})

    assert %{error?: false, body: %{"skills" => [], "total" => 0}} =
             skill.("luis", %{"action" => "list"})

    hidden = skill.("luis", %{"action" => "get", "id" => skill_id})
    missing = skill.("luis", %{"action" => "get", "id" => "skill_missing"})
    assert %{error?: true, body: %{"error" => %{"code" => "not_found"}}} = hidden
    assert %{error?: true, body: %{"error" => %{"code" => "not_found"}}} = missing

    assert %{error?: true, body: %{"error" => %{"code" => "not_found"}}} =
             skill.("luis", %{"action" => "get", "area" => "secret", "name" => "review-plans"})

    assert %{error?: true, body: %{"error" => %{"code" => "area_not_found"}}} =
             skill.("luis", %{"action" => "list", "area" => "secret"})

    assert %{error?: true, body: %{"error" => %{"code" => "area_not_found"}}} =
             skill.("luis", %{"action" => "list", "area" => "nowhere"})

    # nor can they publish there
    assert %{error?: true, body: %{"error" => %{"code" => "area_not_found"}}} =
             publish(skill, "luis", %{"area" => "secret", "name" => "other-skill"})
  end

  test "SK6 list offers only the latest approved version, with owner, notes, level and audience",
       %{
         skill: skill,
         call: call
       } do
    %{body: %{"versionId" => v1}} = publish(skill, "pedro", %{"notes" => "Primera"})
    decide(call, "marta", v1, "approve")
    publish(skill, "pedro", %{"version" => "2.0.0", "notes" => "Pendiente"})

    assert %{error?: false, body: %{"skills" => [item], "total" => 1}} =
             skill.("luis", %{"action" => "list"})

    assert %{
             "name" => "review-plans",
             "area" => "projects",
             "owner" => "role:partner",
             "level" => "optional",
             "audience" => %{"all" => true, "roles" => [], "people" => []},
             "latest" => %{"version" => "1.0.0", "notes" => "Primera"}
           } = item

    refute Map.has_key?(item, "awaiting")
  end

  test "SK7 SK8 the publisher and the owner download a pending version with its hash, anyone else gets not_found; the hash is custody's",
       %{skill: skill, call: call} do
    %{body: %{"sha256" => sha, "documentId" => document_id}} = publish(skill, "pedro")
    version = Map.put(@get, "version", "1.0.0")

    for who <- ["pedro", "marta"] do
      assert %{error?: false, body: %{"state" => "pending", "package" => package}} =
               skill.(who, version)

      assert %{"sha256" => ^sha, "encoding" => "base64", "name" => "review-plans.zip"} = package
      assert Base.decode64!(package["content"]) == @zip
    end

    for who <- ["luis", "reader"] do
      assert %{error?: true, body: %{"error" => %{"code" => "not_found"}}} = skill.(who, version)
    end

    # SK8: custody keeps it with that hash, and shows it to the same two only
    for who <- ["pedro", "marta"] do
      assert %{error?: false, body: %{"sha256" => ^sha}} =
               call.(who, "custody", %{"action" => "get", "documentId" => document_id})
    end

    assert %{error?: true} =
             call.("luis", "custody", %{"action" => "get", "documentId" => document_id})

    # each download is in the history: who and when
    assert %{error?: false, body: %{"history" => history}} = skill.("marta", @get)
    downloads = for %{"kind" => "downloaded_for_review"} = e <- history, do: e
    assert [%{"by" => "pedro", "at" => _}, %{"by" => "marta"}] = downloads
    assert Enum.all?(downloads, &is_binary(&1["at"]))

    # it is not offered, and it is no longer given once approved
    assert %{body: %{"skills" => [%{} = pending_only]}} = skill.("pedro", %{"action" => "list"})
    refute Map.has_key?(pending_only, "latest")
    [%{"id" => id}] = pending_only["awaiting"]
    decide(call, "marta", id, "approve")
    assert %{error?: false, body: approved} = skill.("pedro", version)
    refute Map.has_key?(approved, "package")
  end

  test "SK9 level and audience: optional and everybody by default; the owner defines them; nobody else",
       %{
         skill: skill,
         call: call
       } do
    assert %{error?: true, body: %{"error" => %{"code" => "forbidden", "message" => message}}} =
             publish(skill, "pedro", %{"level" => "required"})

    assert message =~ "owner"

    assert %{error?: false, body: %{"versionId" => id}} =
             publish(skill, "marta", %{
               "level" => "recommended",
               "audience" => %{"roles" => ["role:employee"], "people" => ["pedro"]}
             })

    decide(call, "marta", id, "approve")

    assert %{
             error?: false,
             body: %{
               "level" => "recommended",
               "audience" => %{
                 "all" => false,
                 "roles" => ["role:employee"],
                 "people" => ["pedro"]
               }
             }
           } = skill.("luis", @get)
  end

  test "SK10 repeating publish with the same requestId creates no other version", %{skill: skill} do
    args = %{"requestId" => unique("same")}
    assert %{error?: false, body: %{"versionId" => id} = first} = publish(skill, "pedro", args)
    assert %{error?: false, body: ^first} = publish(skill, "pedro", args)

    assert %{body: %{"skills" => [%{"awaiting" => [%{"id" => ^id}]}]}} =
             skill.("pedro", %{"action" => "list"})
  end

  test "SK11 a key that existed before has no skill capabilities and does not see the tool; a read key cannot publish",
       ctx do
    %{port: port, tokens: tokens, network: network, skill: skill} = ctx

    %{message: %{"result" => %{"tools" => tools}}} =
      rpc(port, tokens["legacy"], network, "tools/list")

    refute "skill" in Enum.map(tools, & &1["name"])
    assert %{error?: true} = skill.("legacy", %{"action" => "list"})

    %{message: %{"result" => %{"tools" => tools}}} =
      rpc(port, tokens["marta"], network, "tools/list")

    assert "skill" in Enum.map(tools, & &1["name"])

    assert %{error?: false} = skill.("reader", %{"action" => "list"})

    assert %{error?: true, body: %{"error" => %{"code" => "forbidden", "message" => message}}} =
             publish(skill, "reader")

    assert message =~ "knowledge.skill.write"
  end

  test "SK11 the presets of the key screen and the labels carry the new capabilities" do
    assert "knowledge.skill.read" in ApiKeyProfiles.permissions("read", false)
    refute "knowledge.skill.write" in ApiKeyProfiles.permissions("read", false)
    assert "knowledge.skill.write" in ApiKeyProfiles.permissions("write", false)
    assert "knowledge.skill.read" in ApiKeyProfiles.for_scopes(["read"])
    refute "knowledge.skill.write" in ApiKeyProfiles.for_scopes(["read"])
    assert "knowledge.skill.write" in ApiKeyProfiles.for_scopes(["write"])

    assert ApiKeyProfiles.permission_label("knowledge.skill.write") != "knowledge.skill.write"
    all = ApiKeyProfiles.all()
    assert "knowledge.skill.read" in all and "knowledge.skill.write" in all

    groups = ApiKeyProfiles.groups(all)

    assert {"Skills", ["knowledge.skill.read", "knowledge.skill.write", "knowledge.skill.govern"]} in groups
  end

  test "SK12 the owner finds the version in explore to_review", %{skill: skill, call: call} do
    %{body: %{"versionId" => id}} = publish(skill, "pedro")

    assert %{error?: false, body: review} = call.("marta", "explore", %{"mode" => "to_review"})

    assert [
             %{
               "id" => ^id,
               "name" => "review-plans",
               "version" => "1.0.0",
               "publishedBy" => "pedro"
             }
           ] =
             review["skillVersions"]

    assert review["totals"]["skillVersions"] == 1

    assert %{error?: false, body: %{"skillVersions" => []}} =
             call.("luis", "explore", %{"mode" => "to_review"})
  end

  test "ADR-049 an unknown argument or action is told apart with a hint", %{skill: skill} do
    assert %{error?: true, body: %{"error" => %{"message" => message}}} =
             skill.("pedro", %{"action" => "get", "skillId" => "skill_1"})

    assert message =~ "id names the skill"

    assert %{error?: true, body: %{"error" => %{"message" => message}}} =
             skill.("pedro", %{"action" => "delete"})

    assert message =~ "publish, list, get, diff, install, report, retire, archive or reactivate"

    assert %{error?: true, body: %{"error" => %{"message" => message}}} =
             skill.("pedro", %{"action" => "publish", "requestId" => unique("r")})

    assert message =~ "name" and message =~ "version"
  end

  # ── cut 2 (SPRINT-014, SK13–SK22): install, report, update handoffs, retire, level ──

  defp release(skill, call, version, content, extra \\ %{}) do
    file = %{
      "name" => "review-plans.zip",
      "mediaType" => "application/zip",
      "content" => Base.encode64(content)
    }

    %{body: %{"versionId" => id} = published} =
      publish(skill, "pedro", %{"version" => version, "file" => file})

    assert %{error?: false, body: %{"results" => [%{"ok" => true} = result]}} =
             decide(call, "marta", id, "approve", extra)

    Map.merge(published, %{"decision" => result})
  end

  defp sha(content), do: Tejente.Knowledge.Shared.Domain.TargetKind.fingerprint(content)

  test "SK15 install gives the approved package with its hash; the agent reports it and the owner sees the count",
       %{skill: skill, call: call} do
    published = release(skill, call, "1.0.0", @zip)
    hash = published["sha256"]

    assert %{
             error?: false,
             body: %{
               "version" => "1.0.0",
               "channel" => "stable",
               "sha256" => ^hash,
               "package" => %{"encoding" => "base64", "content" => content, "sha256" => ^hash}
             }
           } =
             skill.("luis", %{
               "action" => "install",
               "area" => "projects",
               "name" => "review-plans"
             })

    assert Base.decode64!(content) == @zip

    # a wrong hash is refused naming the right one; the right one is kept
    assert %{error?: true, body: %{"error" => %{"code" => "hash_mismatch"}}} =
             skill.(
               "luis",
               Map.merge(@get, %{
                 "action" => "report",
                 "version" => "1.0.0",
                 "sha256" => sha("other")
               })
             )

    assert %{error?: false, body: %{"state" => "installed", "behind" => false}} =
             skill.(
               "luis",
               Map.merge(@get, %{"action" => "report", "version" => "1.0.0", "sha256" => hash})
             )

    assert %{body: %{"installs" => %{"1.0.0" => 1}}} = skill.("marta", @get)
    refute Map.has_key?(skill.("luis", @get).body, "installs")
  end

  test "SK15 a pending version cannot be installed and the error says so; a beta one needs the beta channel",
       %{skill: skill, call: call} do
    %{body: %{"version" => "1.1.0"}} = publish(skill, "pedro", %{"version" => "1.1.0"})
    release(skill, call, "2.0.0", "two", %{"channel" => "beta"})

    assert %{error?: true, body: %{"error" => %{"code" => "not_installable", "message" => m}}} =
             skill.("pedro", %{
               "action" => "install",
               "area" => "projects",
               "name" => "review-plans",
               "version" => "1.1.0"
             })

    assert m =~ "pending"

    assert %{error?: true, body: %{"error" => %{"code" => "no_version_available"}}} =
             skill.("luis", %{
               "action" => "install",
               "area" => "projects",
               "name" => "review-plans"
             })

    assert %{error?: false, body: %{"version" => "2.0.0", "channel" => "beta"}} =
             skill.("luis", %{
               "action" => "install",
               "area" => "projects",
               "name" => "review-plans",
               "channel" => "beta"
             })
  end

  test "SK18 approving v2 sends a handoff anchored to the skill to who carries v1, and the answer counts them",
       %{skill: skill, call: call} do
    v1 = release(skill, call, "1.0.0", @zip)

    assert %{error?: false} =
             skill.(
               "luis",
               Map.merge(@get, %{
                 "action" => "report",
                 "version" => "1.0.0",
                 "sha256" => v1["sha256"]
               })
             )

    v2 = release(skill, call, "2.0.0", "two")
    assert Enum.any?(v2["decision"]["effects"], &(&1 =~ "1 update handoffs sent"))

    assert %{error?: false, body: %{"handoffs" => [handoff]}} =
             call.("luis", "handoff", %{"action" => "inbox"})

    assert %{"anchor" => %{"type" => "skill"}, "from" => "system", "fromSystem" => true} = handoff
    assert [%{"text" => text}] = handoff["messages"]
    assert text =~ "request to weigh"

    # nobody installed anything by itself: luis still carries v1
    assert %{body: %{"installs" => %{"1.0.0" => 1}}} = skill.("marta", @get)
  end

  test "SK17 the owner retires v2 and the catalog offers v1; who is not the owner is refused; a read key cannot report",
       %{skill: skill, call: call} do
    release(skill, call, "1.0.0", @zip)
    release(skill, call, "2.0.0", "two")

    retire = fn who, extra ->
      skill.(
        who,
        Map.merge(
          Map.merge(@get, %{
            "action" => "retire",
            "requestId" => unique("r"),
            "version" => "2.0.0",
            "reason" => "leaks a token"
          }),
          extra
        )
      )
    end

    assert %{error?: true, body: %{"error" => %{"code" => "forbidden"}}} = retire.("luis", %{})

    assert %{error?: false, body: %{"state" => "retired", "offered" => %{"version" => "1.0.0"}}} =
             retire.("marta", %{})

    assert %{body: %{"skills" => [%{"latest" => %{"version" => "1.0.0"}}]}} =
             skill.("luis", %{"action" => "list"})

    assert %{error?: true, body: %{"error" => %{"code" => "not_installable", "message" => m}}} =
             skill.("luis", %{
               "action" => "install",
               "area" => "projects",
               "name" => "review-plans",
               "version" => "2.0.0"
             })

    assert m =~ "retired"

    # the read key installs but cannot say what it carries: report is under skill.write
    assert %{error?: false} =
             skill.("reader", %{
               "action" => "install",
               "area" => "projects",
               "name" => "review-plans"
             })

    assert %{error?: true, body: %{"error" => %{"code" => "forbidden", "message" => message}}} =
             skill.(
               "reader",
               Map.merge(@get, %{"action" => "report", "version" => "1.0.0", "sha256" => "x"})
             )

    assert message =~ "knowledge.skill.write"
  end

  test "SK20 a required skill nobody installed blocks nothing: every tool still answers", %{
    skill: skill,
    call: call
  } do
    release(skill, call, "1.0.0", @zip, %{
      "level" => "required",
      "audience" => %{"roles" => [], "people" => []}
    })

    assert %{body: %{"level" => "required"}} = skill.("luis", @get)

    # luis carries nothing and the skill is required: he can still use the network
    assert %{error?: false} = call.("luis", "whoami", %{})
    assert %{error?: false} = call.("luis", "explore", %{"mode" => "popular"})
    assert %{error?: false} = call.("luis", "list_areas", %{})
    assert %{error?: false} = skill.("luis", %{"action" => "list"})
    assert %{error?: false} = skill.("luis", Map.put(@get, "action", "install"))

    assert %{error?: false, body: %{"tracking" => %{"missing" => missing}}} =
             skill.("marta", @get)

    assert "luis" in missing
  end
end
