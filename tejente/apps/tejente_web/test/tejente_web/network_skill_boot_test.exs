defmodule TejenteWeb.NetworkSkillBootTest do
  @moduledoc "SS6–SS11 (SPRINT-066, ADR-084): the network skill from the creation of a network and from the boot."
  use TejenteWeb.Test.ConnCase, async: false

  import ExUnit.CaptureLog

  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Skills.Domain.{NetworkSkill, Skill, SkillVersion}
  alias Tejente.Knowledge.Skills.Infrastructure.EctoSkillStore, as: Store
  alias Tejente.Networks.Networks.Application.SuspendNetwork
  alias Tejente.Networks.Settings.Application.UpdateNetworkProfile
  alias Tejente.NetworksContracts.NetworkCreated
  alias Tejente.Shared.Actor
  alias TejenteWeb.{Boot, NetworkSkillSubscriber}
  alias TejenteWeb.Test.McpHelpers

  defp create(prefix), do: McpHelpers.create_network(prefix)
  defp unique(prefix), do: create("#{prefix}-#{System.unique_integer([:positive])}")

  defp created(id), do: NetworkSkillSubscriber.handle(%NetworkCreated{network_id: id, name: id})

  defp versions(id) do
    case Store.system(Scope.new(id)) do
      nil -> []
      skill -> Store.versions(Scope.new(id), skill.id)
    end
  end

  defp text(id), do: SkillVersion.latest_approved(versions(id)).package.text

  test "SS6 a created network has its skill at 1.0.0, approved and stable" do
    id = unique("born")

    assert NetworkSkillSubscriber in Application.fetch_env!(
             :tejente_networks,
             Tejente.Networks.Shared.Infrastructure.Outbox
           )[:subscribers]

    assert NetworkCreated in NetworkSkillSubscriber.subscribed_to()
    assert :ok = created(id)

    assert %Skill{kind: :system, name: name} = Store.system(Scope.new(id))
    assert name == "#{id}-net"
    assert [%{version: "1.0.0", state: :approved, channel: :stable}] = versions(id)
    assert text(id) =~ "(#{TejenteWeb.NetworkSkill.base_url()}/n/#{id})"
    assert text(id) =~ "about the company's work and criteria."
  end

  test "SS7 a redelivered event and a second boot publish nothing" do
    id = unique("twice")

    :ok = created(id)
    :ok = created(id)
    :ok = Boot.ensure_system_skills!()
    :ok = Boot.ensure_system_skills!()

    assert [%{version: "1.0.0"}] = versions(id)
  end

  test "SS8 a network that existed before gets the skill at boot, a suspended one does not" do
    old = unique("old")
    paused = unique("paused")
    {:ok, _} = SuspendNetwork.run(%{actor: Actor.system(), id: paused})
    :ok = Boot.ensure_network_status!()

    assert :ok = Boot.ensure_system_skills!()

    assert [%{version: "1.0.0"}] = versions(old)
    assert versions(paused) == []
  end

  test "SS8 a network that cannot be rendered does not stop the others" do
    broken = unique("broken")
    fine = unique("fine")

    failing = fn
      ^broken -> raise "cannot render"
      id -> TejenteWeb.NetworkSkill.ensure(id)
    end

    log = capture_log(fn -> assert :ok = Boot.ensure_system_skills!(failing) end)

    assert log =~ broken
    assert [_] = versions(fine)
    assert versions(broken) == []

    assert capture_log(fn ->
             assert {:error, _} = TejenteWeb.NetworkSkill.ensure("no-such-network")
           end) =~ "no-such-network"
  end

  test "SS10 the core names only tools the router declares" do
    declared =
      for tool <- TejenteWeb.Mcp.Router.__phantom__(:info).tools, do: tool.name

    text =
      NetworkSkill.render(%{
        name: "acme-net",
        network_name: "Acme",
        network_url: "https://tejente.example/n/acme",
        description: nil,
        house_rules: ""
      })

    # what the template puts in code marks that is not a tool: arguments and results
    others =
      ~w(dryRun summary outcome supersedes phase name size sha uploadUrl since nextSince) ++
        ~w(areas answered suggestedArea by)

    named =
      for [_, code] <- Regex.scan(~r/`([^`\n]+)`/, text),
          [word] = Regex.run(~r/^[A-Za-z_]+/, code),
          word not in others,
          uniq: true,
          do: word

    assert named != []
    assert named -- declared == []
  end

  test "SS11 renaming the network keeps the skill name and an archived skill gets no version" do
    id = unique("renamed")
    :ok = created(id)
    boss = TejenteWeb.Test.AuthHelpers.create_user()
    :ok = McpHelpers.add_member(id, boss, "boss", [], true)
    admin = Actor.user(boss.id, :all)

    {:ok, _} =
      UpdateNetworkProfile.run(%{
        actor: admin,
        network: id,
        name: "Initech",
        description: "bridges"
      })

    :ok = Boot.ensure_system_skills!()

    assert Store.system(Scope.new(id)).name == "#{id}-net"
    assert [_, %{version: "1.0.1"}] = versions(id)
    assert text(id) =~ "# Initech ("
    assert text(id) =~ "about bridges."

    skill = Store.system(Scope.new(id))
    {:ok, archived} = Skill.archive(skill, "boss", DateTime.utc_now(), nil)

    Tejente.Knowledge.Shared.Infrastructure.EctoUnitOfWork.in_area(
      Scope.new(id),
      skill.area,
      &Store.save(&1, archived)
    )

    {:ok, _} =
      UpdateNetworkProfile.run(%{actor: admin, network: id, name: "Globex"})

    :ok = Boot.ensure_system_skills!()
    assert length(versions(id)) == 2
  end
end
