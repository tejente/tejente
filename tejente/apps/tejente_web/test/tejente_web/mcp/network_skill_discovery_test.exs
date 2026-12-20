defmodule TejenteWeb.Mcp.NetworkSkillDiscoveryTest do
  @moduledoc "SS19–SS23 (SPRINT-068, ADR-086): the acceptance of the network skill over MCP."
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog
  import TejenteWeb.Test.McpHelpers

  alias Tejente.Accounts.ApiKeys.Application.CreateApiKey
  alias Tejente.Knowledge.Shared.Domain.{Scope, TargetKind}
  alias Tejente.Knowledge.Shared.Infrastructure.EctoUnitOfWork
  alias Tejente.Knowledge.Skills.Domain.{NetworkSkill, SkillVersion}
  alias Tejente.Knowledge.Skills.Infrastructure.EctoSkillStore, as: Store
  alias TejenteWeb.Boot
  alias TejenteWeb.Test.AuthHelpers

  @areas [%{"id" => "projects", "owner" => "role:partner", "policy" => %{"level" => "open"}}]
  @rules "- Ask before you delete."

  setup_all do
    real_connections()
    start_server()
  end

  # a simulation network born as a real one, with an agent of it
  setup %{port: port} do
    network = create_network(unique("net"), @areas)
    :ok = TejenteWeb.NetworkSkillSubscriber.handle(created(network))

    bot = member(network, "bot", :agent, [])
    call = fn token, tool, args -> call(port, token, network, tool, args) end
    {:ok, network: network, name: "#{network}-net", bot: bot, call: call}
  end

  defp created(id), do: %Tejente.NetworksContracts.NetworkCreated{network_id: id, name: id}

  defp whoami(call, token) do
    assert %{error?: false, body: body} = call.(token, "whoami", %{})
    body
  end

  defp setup_and_report(call, token) do
    assert %{error?: false, body: %{"report" => report} = body} =
             call.(token, "skill", %{"action" => "setup"})

    assert %{"sha256" => sha, "package" => %{"content" => content}} = body
    text = Base.decode64!(content)
    assert "sha256:" <> Base.encode16(:crypto.hash(:sha256, text), case: :lower) == sha
    assert %{error?: false, body: %{"state" => "installed"}} = call.(token, "skill", report)
    text
  end

  defp delays(call, token) do
    assert %{error?: false, body: body} =
             call.(token, "pending", %{"types" => ["skill_update"]})

    Enum.flat_map(body["groups"], & &1["items"])
  end

  # an admin with no account role, with the custom key that carries govern (ADR-085): the real path
  defp admin_key(network) do
    user = AuthHelpers.create_user()
    add_member(network, user, "owner", [], true)

    {:ok, %{token: token}} =
      CreateApiKey.run(%{
        id: Ecto.UUID.generate(),
        name: unique("agent"),
        permissions: ["knowledge.skill.read", "knowledge.skill.write", "knowledge.skill.govern"],
        network: network,
        actor: user.actor,
        admin_of: network
      })

    token
  end

  defp change_rules(rules),
    do: %{
      "action" => "setup-update",
      "requestId" => unique("req"),
      "houseRules" => rules,
      "confirm" => true
    }

  defp handoffs(network),
    do: Tejente.Knowledge.Handoffs.Infrastructure.EctoHandoffStore.list(Scope.new(network))

  test "SS19 whoami asks the person for an agent without the skill and not after report", %{
    call: call,
    bot: bot,
    name: name
  } do
    assert %{"name" => ^name, "latestVersion" => "1.0.0", "instruction" => text} =
             whoami(call, bot)["networkSkill"]

    assert text =~ "Ask your person"
    setup_and_report(call, bot)

    assert whoami(call, bot)["networkSkill"] ==
             %{"name" => name, "latestVersion" => "1.0.0", "carriedVersion" => "1.0.0"}
  end

  test "SS19 a key that may not read skills gets no mention", %{
    network: network,
    call: call
  } do
    token = member(network, "blind", :agent, [], ["knowledge.claim.read"])

    refute Map.has_key?(whoami(call, token), "networkSkill")
  end

  test "SS19 whoami answers without it when the skill cannot be read", %{
    call: call,
    bot: bot,
    network: network
  } do
    Tejente.Knowledge.Shared.Infrastructure.Repo.query!(
      "UPDATE knowledge.skill_versions SET data = '{}'::jsonb WHERE network_id = $1",
      [network]
    )

    log =
      capture_log(fn ->
        assert %{"actor" => %{"id" => "bot"}} = body = whoami(call, bot)
        refute Map.has_key?(body, "networkSkill")
      end)

    assert log =~ "left out the network skill"
  end

  test "SS20 after a no whoami is silent, also after new house rules", %{
    call: call,
    bot: bot,
    network: network
  } do
    assert %{error?: false} = call.(bot, "skill", %{"action" => "setup", "declined" => true})
    refute Map.has_key?(whoami(call, bot), "networkSkill")

    assert %{error?: false} = call.(admin_key(network), "skill", change_rules(@rules))
    refute Map.has_key?(whoami(call, bot), "networkSkill")

    setup_and_report(call, bot)
    assert %{"carriedVersion" => "1.0.1"} = whoami(call, bot)["networkSkill"]
  end

  test "SS21 SS22 pending lists the delay of the network skill and no handoff is sent", %{
    call: call,
    bot: bot,
    network: network,
    name: name
  } do
    setup_and_report(call, bot)
    assert delays(call, bot) == []

    assert %{error?: false} = call.(admin_key(network), "skill", change_rules(@rules))

    assert [%{"type" => "skill_update", "summary" => summary} = item] = delays(call, bot)
    assert summary =~ name
    refute Map.has_key?(item, "area")
    assert handoffs(network) == []
  end

  # the history a release with an older core would have left: the same versions, made of that core
  defp as_published_by_an_older_core(network) do
    scope = Scope.new(network)
    skill = Store.system(scope)
    versions = Store.versions(scope, skill.id)
    offered = SkillVersion.latest_approved(versions)

    for v <- versions do
      text =
        if v.id == offered.id, do: v.package.text <> "\nAn older core.\n", else: v.package.text

      package = %{
        v.package
        | core: NetworkSkill.core() - 1,
          text: text,
          size: byte_size(text),
          sha256: TargetKind.fingerprint(text)
      }

      EctoUnitOfWork.in_area(scope, skill.area, &Store.save_version(&1, %{v | package: package}))
    end
  end

  test "SS23 birth, setup, report, new rules, delay, update, new core, refusals, archive", %{
    call: call,
    bot: bot,
    network: network,
    name: name
  } do
    # birth and setup
    assert %{"instruction" => _, "latestVersion" => "1.0.0"} = whoami(call, bot)["networkSkill"]
    assert setup_and_report(call, bot) =~ "None yet."
    refute whoami(call, bot)["networkSkill"]["instruction"]

    # new house rules, the delay and the update
    admin = admin_key(network)

    assert %{error?: false, body: %{"version" => "1.0.1", "published" => true}} =
             call.(admin, "skill", change_rules(@rules))

    assert %{"carriedVersion" => "1.0.0", "instruction" => _} = whoami(call, bot)["networkSkill"]
    assert [_] = delays(call, bot)
    assert handoffs(network) == []
    assert setup_and_report(call, bot) =~ @rules
    assert delays(call, bot) == []

    # the release brings a newer core than the one offered: the rules are kept
    as_published_by_an_older_core(network)
    :ok = Boot.ensure_system_skills!()
    assert [_] = delays(call, bot)
    assert handoffs(network) == []

    text = setup_and_report(call, bot)
    assert text =~ "## House rules\n\n#{@rules}"
    refute text =~ "An older core."
    assert %{"carriedVersion" => "1.1.0"} = whoami(call, bot)["networkSkill"]

    # who is not an admin is refused
    member = member(network, "pedro", :person, ["role:employee"])

    assert %{error?: true, body: %{"error" => %{"code" => "forbidden"}}} =
             call.(member, "skill", change_rules("- Other rules."))

    assert %{error?: true, body: %{"error" => %{"code" => "forbidden"}}} =
             call.(member, "skill", %{
               "action" => "archive",
               "requestId" => unique("req"),
               "name" => name
             })

    # archived: offered and mentioned no more
    assert %{error?: false} =
             call.(admin, "skill", %{
               "action" => "archive",
               "requestId" => unique("req"),
               "name" => name
             })

    refute Map.has_key?(whoami(call, bot), "networkSkill")

    assert %{error?: true, body: %{"error" => %{"code" => "skill_archived"}}} =
             call.(bot, "skill", %{"action" => "setup"})
  end
end
