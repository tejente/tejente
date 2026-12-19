defmodule Tejente.Knowledge.SkillsAcceptanceTest do
  @moduledoc """
  SK30: acceptance of the work «skill library» with two agents in the simulation network of the studio: publish
  v2, approve it on the stable channel, the agent on v1 is told, it updates verifying the hash, the panel shows
  both on v2, retiring v2 sends them back to v1, archiving and reactivating, and a version nobody approved is
  never offered. The two agents are simulated in the test (they decode the package and check the hash
  themselves, as a real agent must); no real network, MCP or agent is involved.
  """
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.SimulationFixture, only: [setup: 0]

  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Handoffs.Application.Inbox
  alias Tejente.Knowledge.Shared.Domain.TargetKind

  alias Tejente.Knowledge.Skills.Application.{
    Archive,
    Follow,
    Install,
    List,
    Panel,
    Publish,
    Reactivate,
    Report,
    Retire
  }

  @owner "socia_directora"
  @publisher "arquitecta_proyectos"
  @skill %{area: "proyectos", name: "revisar-planos"}
  # two agents of two people of the studio
  @laura %{actor: "arquitecta_proyectos", key: "claude-code", key_id: "key_laura"}
  @pablo %{actor: "arquitecto_obra", key: "muse", key_id: "key_pablo"}
  @v1 "PK-planos-1"
  @v2 "PK-planos-2"
  @v3 "PK-planos-3-sin-aprobar"

  defp req, do: "acc-#{System.unique_integer([:positive, :monotonic])}"

  defp publish!(w, version, content) do
    {:ok, r} =
      Publish.run(
        w.d,
        @publisher,
        Map.merge(@skill, %{
          request_id: req(),
          version: version,
          file: %{content: content, name: "planos.zip", media_type: "application/zip"},
          confirm: true,
          compatibility: %{requires: []}
        }),
        %{key: "claude-code", key_id: "key_laura"}
      )

    r
  end

  defp approve!(w, r, extra) do
    {:ok, %{results: [res]}} =
      Decide.run(
        w.d,
        @owner,
        Map.merge(%{request_id: req(), ids: [r.version_id], action: :approve}, extra)
      )

    assert %{ok: true} = res
    res
  end

  # what a careful agent does: ask for the package, check the hash it was given against the bytes, and report
  # with that hash. Returns what it ended up carrying.
  defp update!(w, agent) do
    opts = Map.take(agent, [:key, :key_id])
    assert {:ok, pkg} = Install.run(w.d, agent.actor, @skill, opts)
    bytes = Base.decode64!(pkg.package.content)
    assert TargetKind.fingerprint(bytes) == pkg.sha256

    assert {:ok, %{state: :installed, behind: false}} =
             Report.run(
               w.d,
               agent.actor,
               Map.merge(@skill, %{version: pkg.version, sha256: pkg.sha256}),
               opts
             )

    pkg.version
  end

  defp offered(w, agent) do
    opts = Map.take(agent, [:key, :key_id])
    {:ok, %{skills: skills}} = List.run(w.d, agent.actor, %{area: "proyectos"}, opts)
    for %{latest: %{version: v}} <- skills, do: v
  end

  defp inbox(w, agent) do
    {:ok, %{handoffs: handoffs}} =
      Inbox.run(w.d, agent.actor, %{}, Map.take(agent, [:key, :key_id]))

    handoffs
  end

  defp panel(w) do
    {:ok, %{skills: [row]}} = Panel.run(w.d, @owner)
    row
  end

  defp carried(row),
    do: Map.new(row.carriers, fn c -> {c.version, Enum.map(c.agents, & &1.agent)} end)

  test "SK30 two agents go v1, v2, back to v1, archived, reactivated, and an unapproved version is never offered" do
    w = setup()

    # v1 is approved and both agents carry it
    approve!(w, publish!(w, "1.0.0", @v1), %{level: :recommended})
    assert "1.0.0" == update!(w, @laura)
    assert "1.0.0" == update!(w, @pablo)
    assert %{"1.0.0" => agents} = carried(panel(w))
    assert Enum.sort(agents) == ["claude-code", "muse"]

    # v2 is published and approved on the stable channel: each agent on v1 is told
    v2 = publish!(w, "2.0.0", @v2)
    assert offered(w, @pablo) == ["1.0.0"]
    approve!(w, v2, %{channel: :stable})
    assert offered(w, @laura) == ["2.0.0"] and offered(w, @pablo) == ["2.0.0"]
    assert [%{anchor: %{type: :skill}, agent: "claude-code"}] = inbox(w, @laura)
    assert [%{anchor: %{type: :skill}, agent: "muse"}] = inbox(w, @pablo)

    # both are behind until they update; the panel says who
    assert Enum.sort(Enum.map(panel(w).carriers, & &1.version)) == ["1.0.0"]

    assert [%{agent: a1, offered: "2.0.0"}, %{agent: a2, offered: "2.0.0"}] = panel(w).behind
    assert Enum.sort([a1, a2]) == ["claude-code", "muse"]

    # a hash that is not custody's is refused, and the agent stays where it was
    assert {:error, %{code: :hash_mismatch}} =
             Report.run(
               w.d,
               @laura.actor,
               Map.merge(@skill, %{version: "2.0.0", sha256: TargetKind.fingerprint("tampered")}),
               %{key: "claude-code", key_id: "key_laura"}
             )

    assert "2.0.0" == update!(w, @laura)
    assert "2.0.0" == update!(w, @pablo)

    # a version nobody approved is not offered to anyone, however it is asked for
    v3 = publish!(w, "3.0.0", @v3)
    assert offered(w, @laura) == ["2.0.0"] and offered(w, @pablo) == ["2.0.0"]

    for agent <- [@laura, @pablo] do
      assert {:ok, %{version: "2.0.0"}} =
               Install.run(w.d, agent.actor, @skill, Map.take(agent, [:key, :key_id]))
    end

    # the one who is not its publisher cannot even tell it exists; its publisher is told it is not approved
    assert {:error, %{code: :not_found}} =
             Install.run(w.d, @pablo.actor, Map.put(@skill, :version, "3.0.0"), %{
               key: "muse",
               key_id: "key_pablo"
             })

    assert {:error, %{code: :not_installable}} =
             Install.run(w.d, @laura.actor, Map.put(@skill, :version, "3.0.0"), %{
               key: "claude-code",
               key_id: "key_laura"
             })

    row = panel(w)
    assert %{"2.0.0" => both} = carried(row)
    assert Enum.sort(both) == ["claude-code", "muse"]
    assert Map.keys(carried(row)) == ["2.0.0"]
    assert row.behind == []
    assert [%{version: "3.0.0"}] = row.pending

    # the owner retires v2: the catalog offers v1 again and both agents are told
    assert {:ok, %{offered: %{version: "1.0.0"}, carrying: 2, notified: notified}} =
             Retire.run(
               w.d,
               @owner,
               Map.merge(@skill, %{request_id: req(), version: "2.0.0", reason: "it breaks plans"})
             )

    assert Enum.sort(notified) == ["arquitecta_proyectos", "arquitecto_obra"]
    assert offered(w, @laura) == ["1.0.0"] and offered(w, @pablo) == ["1.0.0"]
    assert "1.0.0" == update!(w, @laura)
    assert "1.0.0" == update!(w, @pablo)
    assert %{"1.0.0" => _} = carried(panel(w))
    assert panel(w).behind == []

    # the version nobody approved was never offered, in all of this
    refute Enum.any?(
             offered(w, @laura) ++ offered(w, @pablo),
             &(&1 == "3.0.0")
           )

    assert %{state: :pending} =
             Tejente.Knowledge.Test.InMemory.SkillStore.get_version(w.d.scope, v3.version_id)

    # archived: out of the catalog, nothing offered, nothing followed; versions and agents stay
    assert {:ok, %{archived: true}} =
             Archive.run(w.d, @owner, Map.put(@skill, :request_id, req()))

    assert offered(w, @laura) == [] and offered(w, @pablo) == []

    assert {:error, %{code: :skill_archived}} =
             Install.run(w.d, @laura.actor, @skill, %{key: "claude-code", key_id: "key_laura"})

    assert {:ok, %{notified: []}} = Follow.run(w.d)

    assert {:ok, %{skills: [], archived: [%{name: "revisar-planos", versions: 3}]}} =
             Panel.run(w.d, @owner)

    # reactivated: back with the latest approved version, still the same agents
    assert {:ok, %{offered: %{version: "1.0.0"}}} =
             Reactivate.run(w.d, @owner, Map.put(@skill, :request_id, req()))

    assert offered(w, @laura) == ["1.0.0"] and offered(w, @pablo) == ["1.0.0"]
    assert Map.keys(carried(panel(w))) == ["1.0.0"]
    assert offered(w, @laura) |> Enum.all?(&(&1 != "3.0.0"))
  end
end
