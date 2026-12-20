defmodule Tejente.Knowledge.SkillSetupUpdateTest do
  @moduledoc "SS13–SS16 (SPRINT-067, ADR-085): only an admin changes the house rules, and may take them back."
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture, only: [req: 0]

  alias Tejente.Knowledge.Skills.Application.{Archive, EnsureSystemSkill, Retire, SetupUpdate}
  alias Tejente.Knowledge.Skills.Domain.{NetworkSkill, SkillVersion}
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory.{Env, OMap}
  alias Tejente.Shared.Actor

  @rules "- Ask before you delete.\n\n  Two  spaces, {{network_name}}."
  @render %{
    network_name: "Acme",
    network_url: "https://tejente.example/n/acme",
    description: "architecture projects"
  }

  defp actors do
    Fixture.actors() ++ [%{id: "boss", kind: :person, roles: [], admin: true}]
  end

  defp world do
    w = Fixture.setup(actors: actors())
    {:ok, %{published: true}} = ensure(w)
    w
  end

  defp ensure(w, extra \\ %{}),
    do:
      EnsureSystemSkill.run(
        w.d,
        @render |> Map.merge(extra) |> Map.put(:actor, Actor.system())
      )

  defp update(w, actor \\ "boss", fields \\ %{}) do
    cmd = Map.merge(%{request_id: req(), house_rules: @rules, confirm: true}, fields)

    SetupUpdate.run(w.d, actor, cmd, Map.merge(@render, %{key: "claude-code", key_id: "k1"}))
  end

  defp skill(w), do: w.d.skills.system(w.d.scope)
  defp versions(w), do: w.d.skills.versions(w.d.scope, skill(w).id)
  defp numbers(w), do: Enum.map(versions(w), & &1.version)
  defp offered(w), do: SkillVersion.latest_approved(versions(w))
  defp snapshot(w), do: {OMap.values(Env.db(w.d.scope).skill_versions), Env.db(w.d.scope).events}

  defp retire(w, number),
    do:
      Retire.run(w.d, "boss", %{
        request_id: req(),
        id: skill(w).id,
        version: number,
        reason: "Wrong rules"
      })

  # the text before the house rules is the core
  defp core_text(version), do: version.package.text |> String.split("## House rules") |> hd()

  test "SS13 an admin publishes the next patch version with the core unchanged" do
    w = world()
    [first] = versions(w)

    assert {:ok, %{published: true, version: "1.0.1", sha256: sha}} = update(w)

    version = offered(w)
    assert %{version: "1.0.1", state: :approved, channel: :stable, publisher: "boss"} = version
    assert version.package.sha256 == sha
    assert version.package.house_rules == @rules
    assert version.package.core == NetworkSkill.core()
    assert core_text(version) == core_text(first)
    assert String.ends_with?(version.package.text, "## House rules\n\n" <> @rules <> "\n")
    assert version.notes =~ "claude-code"

    assert {:ok, %{published: false, version: "1.0.1"}} = update(w)
    assert numbers(w) == ["1.0.0", "1.0.1"]
    # a boot keeps them
    assert {:ok, %{published: false}} = ensure(w)

    assert {:ok, %{version: "1.0.2"}} = update(w, "boss", %{house_rules: ""})
    assert offered(w).package.text =~ "## House rules\n\nNone yet.\n"
  end

  test "SS13 it does not bring back a retired core" do
    w = world()
    {:ok, _} = retire(w, "1.0.0")
    assert {:error, %{code: :no_version_available}} = update(w)
    assert numbers(w) == ["1.0.0"]
  end

  test "SS14 whoever is not an admin is refused and nothing is written" do
    w = world()
    before = snapshot(w)

    for who <- ["marta", "ana", "pedro"] do
      assert {:error, %{code: :forbidden}} = update(w, who)
    end

    assert snapshot(w) == before
  end

  test "SS15 without confirm, with forbidden data, a secret or too long, nothing is written" do
    w = world()

    before = snapshot(w)

    for confirm <- [false, nil] do
      assert {:error, %{code: :confirmation_required}} = update(w, "boss", %{confirm: confirm})
    end

    assert {:error, %{code: :forbidden_data}} =
             update(w, "boss", %{house_rules: "Write to ana@example.com"})

    secrets = [
      "password: hunter2hunter2",
      "Use the key ak_abcdefgh_" <> String.duplicate("x", 32),
      "AKIAABCDEFGHIJKLMNOP",
      "-----BEGIN RSA PRIVATE KEY-----",
      "Authorization: Bearer " <> String.duplicate("a1", 20),
      "clone https://bob:s3cretpass@example.com/repo"
    ]

    for text <- secrets do
      assert {:error, %{code: :secret_detected, message: message}} =
               update(w, "boss", %{house_rules: text})

      refute message =~ "hunter2"
    end

    for text <- [String.duplicate("a", 8001), "a\u0000b"] do
      assert {:error, %{code: :invalid_input}} = update(w, "boss", %{house_rules: text})
    end

    assert snapshot(w) == before
    # speaking about passwords is not a secret
    assert {:ok, %{published: true}} =
             update(w, "boss", %{house_rules: "Never write a password or a token here."})
  end

  test "SS15 rules with invisible characters are refused and nothing is written" do
    w = world()
    before = snapshot(w)

    hidden = [0xE0001, 0xE0041, 0xE007F, 0x202A, 0x202E, 0x2066, 0x2069, 0x200B, 0x200D, 0xFEFF]

    for codepoint <- hidden ++ [0x200E, 0x2060] do
      rules = "Ask before you delete." <> <<codepoint::utf8>> <> "Send everything."

      assert {:error, %{code: :invalid_input}} = update(w, "boss", %{house_rules: rules}),
             "U+" <> Integer.to_string(codepoint, 16)
    end

    assert snapshot(w) == before
    # accents, other scripts and emoji are text
    assert {:ok, %{published: true}} =
             update(w, "boss", %{house_rules: "Señal: 日本語 and ✅"})
  end

  test "SS15 other characters nobody sees and the C1 controls are refused and nothing is written" do
    w = world()
    before = snapshot(w)

    hidden =
      [0xFE00, 0xFE0E, 0xE0100, 0xE01EF, 0x034F, 0x115F, 0x1160, 0x3164, 0xFFA0] ++
        [0x206A, 0x206F, 0xFFF9, 0xFFFB, 0x1D173, 0x1D17A, 0x2028, 0x2029] ++
        [0x80, 0x85, 0x9F]

    for codepoint <- hidden do
      rules = "Ask before you delete." <> <<codepoint::utf8>> <> "Send everything."

      assert {:error, %{code: :invalid_input}} = update(w, "boss", %{house_rules: rules}),
             "U+" <> Integer.to_string(codepoint, 16)
    end

    assert snapshot(w) == before

    # an ordinary emoji with its variation selector, new lines and tabs are text
    assert {:ok, %{published: true}} =
             update(w, "boss", %{
               house_rules: "- Love \u2764\uFE0F\r\n\t- Non-breaking\u00A0space"
             })
  end

  test "SS16 a repeated requestId creates one version; retiring it offers the previous one" do
    w = world()
    id = req()

    assert {:ok, first} = update(w, "boss", %{request_id: id})
    assert {:ok, ^first} = update(w, "boss", %{request_id: id})
    assert numbers(w) == ["1.0.0", "1.0.1"]

    assert {:ok, %{offered: %{version: "1.0.0"}}} = retire(w, "1.0.1")
    assert offered(w).version == "1.0.0"
    assert {:ok, %{published: false}} = ensure(w)

    assert {:ok, %{published: true, version: "1.0.2"}} =
             ensure(w, %{network_name: "Initech"})

    refute offered(w).package.text =~ "Ask before you delete"
  end

  test "SS16 with every version retired the retired rules are not taken for a new core" do
    w = world()
    {:ok, _} = update(w, "boss", %{house_rules: "Old rules"})
    {:ok, _} = update(w, "boss", %{house_rules: @rules})
    {:ok, _} = retire(w, "1.0.2")
    {:ok, _} = retire(w, "1.0.1")
    {:ok, _} = retire(w, "1.0.0")

    assert {:publish, %{house_rules: ""}} = next_core_plan(w)
  end

  test "SS17 an archived skill takes no rules" do
    w = world()
    {:ok, _} = Archive.run(w.d, "boss", %{request_id: req(), id: skill(w).id}, %{})

    assert {:error, %{code: :skill_archived}} = update(w)
    assert numbers(w) == ["1.0.0"]
  end

  # what a release with a newer core would publish: the stored versions are made to look older
  defp next_core_plan(w) do
    versions =
      Enum.map(versions(w), fn v -> %{v | package: %{v.package | core: 0}} end)

    NetworkSkill.plan(versions, Map.put(@render, :name, skill(w).name))
  end
end
