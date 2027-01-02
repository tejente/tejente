defmodule Tejente.Knowledge.NetworkSkillTest do
  @moduledoc "SS6–SS11 (SPRINT-066, ADR-084): the network skill is born with the network and follows the core."
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Skills.Application.{EnsureSystemSkill, List}
  alias Tejente.Knowledge.Skills.Domain.{NetworkSkill, Skill, SkillVersion}
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory.{Env, OMap}
  alias Tejente.Shared.Actor

  @at ~U[2026-12-20 09:00:00Z]
  @url "https://tejente.example/n/acme"

  @fixture Path.expand("../../fixtures/network_skill.json", __DIR__)
           |> File.read!()
           |> JSON.decode!()

  defp world, do: Fixture.setup()

  defp input(extra),
    do:
      Map.merge(
        %{
          actor: Actor.system(),
          network_name: "Acme",
          network_url: @url,
          description: "architecture projects"
        },
        extra
      )

  defp ensure(w, extra \\ %{}), do: EnsureSystemSkill.run(w.d, input(extra))

  defp skill(w), do: w.d.skills.system(w.d.scope)
  defp versions(w), do: w.d.skills.versions(w.d.scope, skill(w).id)
  defp numbers(w), do: Enum.map(versions(w), & &1.version)
  defp offered(w), do: SkillVersion.latest_approved(versions(w))
  defp count(w), do: length(OMap.values(Env.db(w.d.scope).skill_versions))

  # what another release left: a version of the system skill made with `core` and `rules`
  defp seed(w, core, rules, number \\ "1.0.0", fields \\ %{}) do
    {:ok, s} =
      case skill(w) do
        nil -> Skill.system(%{id: "skill_sys", name: "acme-net", by: "system", at: @at})
        s -> {:ok, s}
      end

    {:ok, v} =
      SkillVersion.system_version(%{
        id: "skillv_#{number}",
        skill_id: s.id,
        version: number,
        notes: "Core",
        text: "core #{core} #{number}\n" <> rules,
        core: core,
        house_rules: rules,
        by: "system",
        at: @at
      })

    w.d.uow.in_area(w.d.scope, s.area, fn tx ->
      :ok = w.d.skills.save(tx, s)
      :ok = w.d.skills.save_version(tx, struct!(v, fields))
    end)
  end

  defp area_skill(w, name, id) do
    {:ok, s} = Skill.create(%{id: id, area: "projects", name: name, by: "marta", at: @at})
    w.d.uow.in_area(w.d.scope, "projects", &w.d.skills.save(&1, s))
    s
  end

  test "SS6 the first run publishes 1.0.0, approved and stable, with the network's name and topic" do
    w = world()

    assert {:ok, %{published: true, name: name, version: "1.0.0"}} = ensure(w)
    assert name == "#{w.d.scope.network_id}-net"

    assert %{state: :approved, channel: :stable, version: "1.0.0", package: package} = offered(w)
    assert package.core == NetworkSkill.core()
    assert package.house_rules == ""
    assert package.text =~ "name: #{name}\n"
    assert package.text =~ "# Acme (#{@url})"
    assert package.text =~ "about architecture projects."
    assert package.text =~ "## House rules\n\nNone yet.\n"
    refute package.text =~ "{{"
    assert Enum.all?(Env.db(w.d.scope).events |> Enum.to_list(), &is_nil(&1.area))
  end

  test "SS6 without a description the topic is generic, and the frontmatter stays one safe line" do
    w = world()

    {:ok, _} = ensure(w, %{description: nil, network_name: "Acme: Labs\nOne"})
    text = offered(w).package.text
    [_, front, body] = String.split(text, "---\n", parts: 3)

    assert front =~ "about the company's work and criteria."
    assert front =~ "with Acme - Labs One, the Tejente"
    assert length(String.split(front, "\n", trim: true)) == 2
    assert body =~ "# Acme: Labs One (#{@url})"
  end

  test "SS10 no run of # starts a comment in the frontmatter" do
    for name <- ["a ##b", "a #b", "#b a", "a ### # b"] do
      text =
        NetworkSkill.render(%{
          name: "acme-net",
          network_name: name,
          network_url: @url,
          description: name <> " ##tail",
          house_rules: ""
        })

      [_, front, _] = String.split(text, "---\n", parts: 3)
      refute front =~ ~r/(^|\s)#/, name
      assert front =~ "tail."
    end
  end

  test "SS6 the name is cut to fit 64 characters and gives way to an area skill that holds it" do
    long = String.duplicate("a", 63)
    cut = NetworkSkill.name(long, [])
    assert cut == String.duplicate("a", 60) <> "-net"
    assert Skill.valid_name?(cut)

    second = NetworkSkill.name(long, [cut])
    assert second == String.duplicate("a", 58) <> "-net-2"
    assert NetworkSkill.name("acme", ["acme-net", "acme-net-2"]) == "acme-net-3"
    assert NetworkSkill.name(String.duplicate("a", 59) <> "-b", []) =~ ~r/a-net$/

    w = world()
    mine = "#{w.d.scope.network_id}-net"
    theirs = area_skill(w, mine, "skill_area")

    assert {:ok, %{name: name}} = ensure(w)
    assert name == mine <> "-2"
    assert w.d.skills.get(w.d.scope, "skill_area") == theirs
    assert offered(w).package.text =~ "name: #{name}\n"
    assert {:ok, %{published: false}} = ensure(w)
  end

  test "SS6 only the system runs it" do
    w = world()

    assert {:error, %{code: :forbidden}} =
             ensure(w, %{actor: Actor.user("marta", :all)})

    assert skill(w) == nil
  end

  test "SS7 running it again publishes nothing" do
    w = world()
    {:ok, %{published: true}} = ensure(w)

    assert {:ok, %{published: false}} = ensure(w)
    assert {:ok, %{published: false}} = ensure(w)
    assert count(w) == 1
  end

  test "SS8 a suspended or deleted network is skipped" do
    for status <- [:suspended, :deleted] do
      w = world()
      :ok = w.d.network_status.record(w.d.scope, status)

      assert {:ok, %{published: false}} = ensure(w)
      assert skill(w) == nil
    end
  end

  test "SS9 a new core bumps the minor and keeps the house rules byte for byte" do
    w = world()
    rules = "- Ask first.\n\n  Two  spaces, {{network_name}} and a tab\t."
    seed(w, 0, rules, "1.0.2")

    assert {:ok, %{published: true, version: "1.1.0"}} = ensure(w)
    assert offered(w).package.house_rules == rules
    assert offered(w).package.core == NetworkSkill.core()
    assert String.ends_with?(offered(w).package.text, "## House rules\n\n" <> rules <> "\n")
  end

  test "SS9 any other change of the text bumps the patch and keeps the rules" do
    w = world()
    {:ok, _} = ensure(w)

    assert {:ok, %{version: "1.0.1"}} = ensure(w, %{description: "bridges"})
    assert numbers(w) == ["1.0.0", "1.0.1"]
  end

  test "SS9 an older core never overwrites a newer one" do
    w = world()
    seed(w, NetworkSkill.core() + 1, "kept")

    assert {:ok, %{published: false}} = ensure(w)
    assert numbers(w) == ["1.0.0"]
  end

  test "SS9 a core the administrator retired is not published again" do
    w = world()
    seed(w, 0, "old")
    seed(w, NetworkSkill.core(), "old", "1.1.0", %{state: :retired})

    assert {:ok, %{published: false}} = ensure(w)
    assert numbers(w) == ["1.0.0", "1.1.0"]
  end

  test "SS11 a rename changes the text and keeps the name" do
    w = world()
    {:ok, %{name: name}} = ensure(w)

    assert {:ok, %{name: ^name, version: "1.0.1"}} = ensure(w, %{network_name: "Initech"})
    assert skill(w).name == name
    assert offered(w).package.text =~ "# Initech ("
    assert {:ok, %{total: 1}} = List.run(w.d, "marta", %{})
  end

  test "SS11 an archived skill gets no version" do
    w = world()
    seed(w, 0, "old")
    {:ok, archived} = Skill.archive(skill(w), "boss", @at, nil)
    w.d.uow.in_area(w.d.scope, archived.area, &w.d.skills.save(&1, archived))

    assert {:ok, %{published: false}} = ensure(w)
    assert count(w) == 1
  end

  test "SS11 with every version retired only a new core publishes one" do
    w = world()
    seed(w, NetworkSkill.core(), "old", "1.0.0", %{state: :retired})
    assert {:ok, %{published: false}} = ensure(w, %{network_name: "Initech"})

    w = world()
    seed(w, 0, "old", "1.0.0", %{state: :retired})
    assert {:ok, %{published: true, version: "1.1.0"}} = ensure(w)
    assert offered(w).package.house_rules == "old"
  end

  test "SS24 the new core says how to work by phase, keeps the house rules and is not important" do
    w = world()
    rules = "- Ask first."
    seed(w, 1, rules, "1.0.3")

    assert {:ok, %{published: true, version: "1.1.0"}} = ensure(w)
    %{package: package} = offered(w)
    assert package.core == NetworkSkill.core()
    refute NetworkSkill.important?(2)
    assert package.house_rules == rules
    assert package.text =~ "`pending` and `work search` with `phase`"
    assert package.text =~ "same phase names in every workflow"
  end

  test "WF48 the new core offers workflow subscribe and keeps the house rules" do
    w = world()
    rules = "- Ask first."
    seed(w, 3, rules, "1.1.0")

    assert {:ok, %{published: true, version: "1.2.0"}} = ensure(w)
    %{package: package} = offered(w)
    assert package.core >= 4
    refute NetworkSkill.important?(4)
    assert package.house_rules == rules
    assert package.text =~ "offer `workflow subscribe`"
  end

  test "CH17 the new core recommends catch_up with a kept date, keeps the house rules and is not important" do
    w = world()
    seed(w, 4, "Answer in Spanish.")
    ensure(w)

    package = offered(w).package
    assert package.core >= 5
    assert package.text =~ "`catch_up`"
    assert package.text =~ "nextSince"
    assert package.text =~ "Not in every session"
    assert package.text =~ "Answer in Spanish."
    refute NetworkSkill.important?(5)
  end

  test "FM57 the new core says that data collected again and again is a form, and is not important" do
    w = world()
    seed(w, 5, "Answer in Spanish.")
    ensure(w)

    package = offered(w).package
    assert package.core >= 6
    assert package.text =~ "again and again is a `form`"
    assert package.text =~ "Answer in Spanish."
    refute NetworkSkill.important?(6)
  end

  test "CU10 the skill says to use the upload link for anything that is not small text" do
    text =
      NetworkSkill.render(%{
        name: "acme-net",
        network_name: "Acme",
        network_url: "https://tejente.example/n/acme",
        house_rules: ""
      })

    assert text =~ "not small text, use the upload link"
    assert text =~ "`name`, `size` and `sha256`"
    refute NetworkSkill.important?(6)
  end

  test "SS25 core 7 says to look for the criterion before acting, is important and keeps the house rules" do
    w = world()
    rules = "- Ask first.\n\n  Two  spaces, {{network_name}} and a tab\t."
    seed(w, 6, rules, "1.3.2")

    assert {:ok, %{published: true, version: "1.4.0"}} = ensure(w)
    %{package: package} = offered(w)
    assert package.core >= 7
    assert NetworkSkill.important?(7)
    assert package.house_rules == rules
    assert String.ends_with?(package.text, "## House rules\n\n" <> rules <> "\n")

    [_, front, body] = String.split(package.text, "---\n", parts: 3)
    assert front =~ "always before acting for the company, even if nobody asks you to check"

    assert body =~
             ~r/## Before you answer\n.*\n## Before you act\n.*\n## When you learn something\n/s

    assert body =~ "is not executed by you without it (see \"Before you act\")."
    assert body =~ "- `report_gap` with `suggestedArea`, addressed to whoever can answer."
    assert body =~ "\"Before you act\" applies to every action."
    assert body =~ "With nobody there to say yes, leave prepared"
  end

  test "SS26 the description fits 1024 characters with the longest network name and topic" do
    text =
      NetworkSkill.render(%{
        name: String.duplicate("s", 60) <> "-net",
        network_name: String.duplicate("n", 100),
        network_url: @url,
        description: String.duplicate("t", 300),
        house_rules: ""
      })

    [_, description] = Regex.run(~r/^description: (.*)$/m, text)
    assert description =~ String.duplicate("n", 100)
    assert description =~ String.duplicate("t", 300)
    assert description =~ "before acting for the company"
    assert String.length(description) <= 1024
  end

  test "SS26 no value of the rendered frontmatter holds what plain YAML cannot" do
    for text <- ["projects", "Acme: Labs #1", "#a: b # c:", "a ## b : c"] do
      rendered =
        NetworkSkill.render(%{
          name: "acme-net",
          network_name: text,
          network_url: @url,
          description: text,
          house_rules: ""
        })

      [_, front, _] = String.split(rendered, "---\n", parts: 3)
      lines = String.split(front, "\n", trim: true)
      assert [_, _] = lines

      for line <- lines do
        [_, value] = String.split(line, ": ", parts: 2)
        refute value =~ ": ", value
        refute value =~ " #", value
      end
    end
  end

  test "SS10 the rendered core is its fixture, byte for byte" do
    assert NetworkSkill.core() == @fixture["core"]
    assert NetworkSkill.important?(NetworkSkill.core()) == @fixture["important"]

    for %{"input" => input, "text" => text} <- @fixture["renders"] do
      rendered =
        NetworkSkill.render(%{
          name: input["name"],
          network_name: input["network_name"],
          network_url: input["network_url"],
          description: input["description"],
          house_rules: input["house_rules"]
        })

      assert rendered == text
    end
  end
end
