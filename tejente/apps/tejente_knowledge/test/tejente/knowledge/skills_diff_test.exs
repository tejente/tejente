defmodule Tejente.Knowledge.SkillsDiffTest do
  @moduledoc """
  SK33, SK35, SK37–SK41 (SPRINT-142): skill diff. In-memory world; no network; packages made in memory.
  """
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture, only: [req: 0]

  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Shared.Domain.{Area, TargetKind}
  alias Tejente.Knowledge.Shared.Infrastructure.NetworkStatusSubscriber

  alias Tejente.Knowledge.Skills.Application.{
    Archive,
    Diff,
    Install,
    Publish,
    Report,
    Retire,
    Setup
  }

  alias Tejente.Knowledge.Skills.Domain.{Skill, SkillVersion}
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory.{Env, OMap}
  alias Tejente.Knowledge.Test.ZipFixture, as: Zip
  alias Tejente.NetworksContracts.NetworkSuspended

  @agent_a %{key: "claude-code", key_id: "key_a"}
  @agent_b %{key: "muse", key_id: "key_b"}
  @skill %{area: "projects", name: "review-plans"}

  defp world do
    secret = %Area{
      id: "secret",
      owner: "role:partner",
      policy: Fixture.policy(level: :open, default_visibility: "role:partner")
    }

    actors =
      Fixture.actors() ++ [%{id: "boss", kind: :person, roles: [], admin: true}]

    Fixture.setup(areas: Fixture.areas() ++ [secret], actors: actors)
  end

  defp zip(files, root \\ "skill"),
    do: Zip.zip(for {name, data} <- files, do: {Path.join(root, name), data})

  @v1 [{"SKILL.md", "# Skill\nstep one\n"}, {"old.txt", "gone soon\n"}]
  @v2 [{"SKILL.md", "# Skill\nstep 1\n"}, {"scripts/send.sh", "curl example.com\n"}]

  defp publish!(w, version, content, fields \\ %{}) do
    {as, fields} = Map.pop(Map.new(fields), :as, "pedro")

    cmd =
      Map.merge(
        %{
          request_id: req(),
          area: "projects",
          name: "review-plans",
          version: version,
          notes: "notes of #{version}",
          file: %{content: content, name: "s.zip", media_type: "application/zip"},
          confirm: true
        },
        fields
      )

    {:ok, r} = Publish.run(w.d, as, cmd)
    r
  end

  defp decide(w, id, action, extra \\ %{}) do
    {:ok, %{results: [%{ok: true}]}} =
      Decide.run(
        w.d,
        "marta",
        Map.merge(%{request_id: req(), ids: [id], action: action}, extra)
      )
  end

  defp release!(w, version, content, extra \\ %{}) do
    r = publish!(w, version, content)
    decide(w, r.version_id, :approve, extra)
    r
  end

  defp retire!(w, version) do
    {:ok, _} =
      Retire.run(
        w.d,
        "marta",
        Map.merge(@skill, %{request_id: req(), version: version, reason: "bad"})
      )
  end

  defp diff(w, actor, fields \\ %{}, opts \\ @agent_a),
    do: Diff.run(w.d, actor, Map.merge(@skill, Map.new(fields)), opts)

  defp diff!(w, actor, fields, opts \\ @agent_a) do
    assert {:ok, r} = diff(w, actor, fields, opts)
    r
  end

  defp report!(w, actor, version, content, opts \\ @agent_a) do
    cmd = Map.merge(@skill, %{version: version, sha256: TargetKind.fingerprint(content)})
    {:ok, _} = Report.run(w.d, actor, cmd, opts)
  end

  defp install!(w, actor, fields, opts) do
    {:ok, _} = Install.run(w.d, actor, Map.merge(@skill, Map.new(fields)), opts)
  end

  defp db(w), do: Env.db(w.d.scope)
  defp versions(w), do: db(w).skill_versions |> OMap.values()
  defp version!(w, number), do: Enum.find(versions(w), &(&1.version == number))

  defp downloads(w),
    do:
      for(
        v <- versions(w),
        e <- v.history,
        e.kind == :downloaded_for_review,
        do: {v.version, e.by}
      )

  defp events(w, type), do: Enum.count(db(w).events, &(&1.type == type))

  defp two(w, v1 \\ @v1, v2 \\ @v2) do
    release!(w, "1.0.0", zip(v1, "skill-1.0.0"))
    release!(w, "1.1.0", zip(v2, "skill-1.1.0"))
    w
  end

  @both %{from: "1.0.0", to: "1.1.0"}

  describe "what changes" do
    test "SK33 SK36 a file added, one removed and one changed, with their lines and counts" do
      r = diff!(two(world()), "luis", @both)

      assert %{name: "review-plans", area: "projects", changed: true} = r
      assert %{version: "1.0.0", state: :approved, notes: "notes of 1.0.0"} = r.from
      assert %{version: "1.1.0", state: :approved} = r.to
      refute Map.has_key?(r, :older)

      assert [skill, old, script] = r.files
      assert %{path: "SKILL.md", change: :changed, added: 1, removed: 1} = skill
      assert skill.lines == "@@ -1,2 +1,2 @@\n # Skill\n-step one\n+step 1"
      assert %{path: "old.txt", change: :removed, added: 0, removed: 1} = old
      assert %{path: "scripts/send.sh", change: :added, added: 1, removed: 0} = script
      assert script.lines =~ "+curl example.com"
      assert r.marks.scripts == ["scripts/send.sh"]
    end

    test "SK33 the same files under another root folder are no change" do
      r = diff!(two(world(), @v1, @v1), "luis", @both)
      assert %{changed: true, files: []} = r
      assert r.note =~ "No file changes"
    end

    test "SK33 a text package against a zip with only SKILL.md compares that file" do
      w = world()
      release!(w, "1.0.0", "# Skill\nstep one\n")
      release!(w, "1.1.0", zip([{"SKILL.md", "# Skill\nstep two\n"}], "s"))

      assert [%{path: "SKILL.md", change: :changed, added: 1, removed: 1}] =
               diff!(w, "luis", @both).files
    end
  end

  describe "the versions by default (SK38)" do
    test "SK38 from the reported one to the offered one" do
      w = world()
      release!(w, "1.0.0", zip(@v1))
      report!(w, "luis", "1.0.0", zip(@v1))
      release!(w, "1.1.0", zip(@v2))

      assert %{from: %{version: "1.0.0"}, to: %{version: "1.1.0"}} = diff!(w, "luis", %{})
    end

    test "SK38 the offered one may be older, after a retirement, and the answer says so" do
      w = two(world())
      report!(w, "luis", "1.1.0", zip(@v2, "skill-1.1.0"))
      retire!(w, "1.1.0")

      r = diff!(w, "luis", %{})
      assert %{from: %{version: "1.1.0"}, to: %{version: "1.0.0"}, older: true} = r
      assert r.note =~ "older"
    end

    test "SK38 with nothing reported it asks for from; a trial and another agent's report are not it" do
      w = two(world())
      report!(w, "luis", "1.0.0", zip(@v1, "skill-1.0.0"), @agent_b)

      trial = Map.merge(@skill, %{version: "1.0.0", trial: true})
      {:ok, _} = Report.run(w.d, "luis", trial, @agent_a)

      assert {:error, %{code: :invalid_input, message: m}} = diff(w, "luis")
      assert m =~ "from"
    end

    test "SK38 the same version says that nothing changes" do
      w = two(world())
      report!(w, "luis", "1.1.0", zip(@v2, "skill-1.1.0"))

      assert %{changed: false, files: [], note: note} = diff!(w, "luis", %{})
      assert note =~ "nothing changes"
    end

    test "SK38 two versions of the same package change nothing" do
      w = world()
      release!(w, "1.0.0", zip(@v1))
      release!(w, "1.1.0", zip(@v1))
      assert %{changed: false, files: []} = diff!(w, "luis", @both)
    end

    test "SK38 to is what the agent is offered on its channel, and channel changes it" do
      w = world()
      release!(w, "1.0.0", zip(@v1))
      report!(w, "luis", "1.0.0", zip(@v1))
      release!(w, "2.0.0", zip(@v2), %{channel: :beta})

      assert %{to: %{version: "1.0.0"}} = diff!(w, "luis", %{})
      assert %{to: %{version: "2.0.0"}} = diff!(w, "luis", %{channel: "beta"})
      assert {:error, %{code: :invalid_input}} = diff(w, "luis", %{channel: "nightly"})
    end

    test "SK38 a version the agent cannot take is not the offered one" do
      w = world()
      release!(w, "1.0.0", zip(@v1))
      report!(w, "luis", "1.0.0", zip(@v1))
      needs = publish!(w, "2.0.0", zip(@v2), %{compatibility: %{requires: ["python3"]}})
      decide(w, needs.version_id, :approve)

      assert %{to: %{version: "1.0.0"}} = diff!(w, "luis", %{})
      assert %{to: %{version: "2.0.0"}} = diff!(w, "luis", %{agent: %{has: ["python3"]}})
    end
  end

  describe "a retired version (SK39)" do
    defp retired_world do
      w = two(world())
      report!(w, "luis", "1.0.0", zip(@v1, "skill-1.0.0"))
      w
    end

    defp names_only!(r) do
      assert r.restricted =~ "install"

      for f <- r.files, do: assert(Map.keys(f) -- [:path, :change] == [], inspect(f))
      assert Enum.map(r.files, & &1.change) == [:changed, :removed, :added]
      refute inspect(r.files) =~ "curl"
    end

    test "SK39 who only reported it gets names and kinds of change, from either side" do
      w = retired_world()
      retire!(w, "1.0.0")

      names_only!(diff!(w, "luis", %{to: "1.1.0"}))

      swapped = diff!(w, "luis", %{from: "1.1.0", to: "1.0.0"})
      assert swapped.restricted
      for f <- swapped.files, do: assert(Map.keys(f) -- [:path, :change] == [])
      assert swapped.marks.scripts == []
      refute Map.has_key?(swapped.marks, :invisible)

      assert [%{path: "SKILL.md", change: :changed} = only] =
               diff!(w, "luis", %{to: "1.1.0", path: "SKILL.md"}).files

      assert Map.keys(only) -- [:path, :change] == []
      refute Map.has_key?(diff!(w, "luis", %{to: "1.1.0"}).from, :size)
    end

    test "SK39 who received it through install sees its lines, also from another of their agents" do
      w = retired_world()
      install!(w, "luis", %{version: "1.0.0"}, @agent_b)
      retire!(w, "1.0.0")

      r = diff!(w, "luis", %{to: "1.1.0"})
      refute Map.has_key?(r, :restricted)
      assert [%{lines: lines, size_before: _} | _] = r.files
      assert lines =~ "-step one"
    end

    test "SK39 an install of another version, or of another person, does not give it" do
      w = retired_world()
      install!(w, "luis", %{version: "1.1.0"}, @agent_b)
      install!(w, "ana", %{version: "1.0.0"}, @agent_a)
      retire!(w, "1.0.0")

      names_only!(diff!(w, "luis", %{to: "1.1.0"}))
    end

    test "SK39 who published it and who governs the skill see it" do
      w = retired_world()
      retire!(w, "1.0.0")

      for actor <- ["pedro", "marta"] do
        r = diff!(w, actor, @both)
        refute Map.has_key?(r, :restricted)
        assert hd(r.files).lines =~ "-step one"
      end
    end

    test "SK39 an install record with no history of the version does not crash" do
      w = retired_world()
      install!(w, "luis", %{version: "1.1.0"}, @agent_b)
      retire!(w, "1.0.0")

      Env.update_db(w.d.scope, fn db ->
        installs =
          Enum.reduce(OMap.values(db.skill_installs), db.skill_installs, fn i, acc ->
            old = [%{at: nil, kind: :delivered}, %{at: nil, kind: :delivered, detail: nil}]
            OMap.put(acc, i.id, %{i | history: old})
          end)

        %{db | skill_installs: installs}
      end)

      names_only!(diff!(w, "luis", %{to: "1.1.0"}))
    end
  end

  describe "pending and rejected versions (SK40)" do
    defp pending_world do
      w = world()
      release!(w, "1.0.0", zip(@v1))
      publish!(w, "1.1.0", zip(@v2))
      w
    end

    test "SK40 its reviewers compare it, and each call leaves one history entry and one event" do
      w = pending_world()

      assert %{to: %{state: :pending}, files: [_, _, _]} = diff!(w, "marta", @both)
      assert downloads(w) == [{"1.1.0", "marta"}]
      assert events(w, "SkillVersionDownloaded") == 1

      assert %{changed: true} = diff!(w, "pedro", %{from: "1.1.0", to: "1.0.0"})
      assert downloads(w) == [{"1.1.0", "marta"}, {"1.1.0", "pedro"}]
      assert events(w, "SkillVersionDownloaded") == 2
      assert List.last(version!(w, "1.1.0").history).detail == %{key: "claude-code"}
    end

    test "SK40 two pending versions leave one entry each, and one with itself none" do
      w = pending_world()
      publish!(w, "1.2.0", zip(@v1, "x"))
      publish!(w, "1.3.0", zip([{"SKILL.md", "other"}]))

      diff!(w, "marta", %{from: "1.1.0", to: "1.3.0"})
      assert Enum.sort(downloads(w)) == [{"1.1.0", "marta"}, {"1.3.0", "marta"}]

      assert %{changed: false} = diff!(w, "marta", %{from: "1.1.0", to: "1.1.0"})
      assert length(downloads(w)) == 2
    end

    test "SK40 anyone else gets the not_found of a version that does not exist, from either side" do
      w = pending_world()

      for args <- [%{from: "1.0.0", to: "V"}, %{from: "V", to: "1.0.0"}, %{from: "V", to: "V"}] do
        answer = fn number ->
          fields = Map.new(args, fn {k, v} -> {k, if(v == "V", do: number, else: v)} end)
          assert {:error, %{code: :not_found, message: message}} = diff(w, "luis", fields)
          String.replace(message, number, "V")
        end

        assert answer.("1.1.0") == answer.("9.9.9")
      end

      # nor is it what the agent is offered
      report!(w, "luis", "1.0.0", zip(@v1))
      assert %{changed: false} = diff!(w, "luis", %{})
      assert downloads(w) == []
      assert events(w, "SkillVersionDownloaded") == 0
    end

    test "SK40 a rejected version is refused to its reviewers and not found for the rest" do
      w = pending_world()
      decide(w, version!(w, "1.1.0").id, :reject, %{reason: "no"})

      for fields <- [@both, %{from: "1.1.0", to: "1.0.0"}, %{from: "1.1.0", to: "1.1.0"}] do
        for reviewer <- ["marta", "pedro"] do
          assert {:error, %{code: :version_rejected}} = diff(w, reviewer, fields)
        end

        assert {:error, %{code: :not_found}} = diff(w, "luis", fields)
      end

      assert downloads(w) == []
    end

    test "SK40 a refused call writes nothing" do
      w = pending_world()
      assert {:error, %{code: :not_found}} = diff(w, "marta", %{from: "1.0.0", to: "9.0.0"})

      assert {:error, %{code: :not_found}} =
               diff(w, "marta", %{from: "1.0.0", to: "1.1.0", path: "nope"})

      publish!(w, "1.2.0", Zip.zip([{"a", "1"}, {"a", "2"}]))

      assert {:error, %{code: :package_repeated_path}} =
               diff(w, "marta", %{from: "1.0.0", to: "1.2.0"})

      assert downloads(w) == []
    end
  end

  describe "who sees the skill (SK6)" do
    test "SK6 NL1 a hidden skill answers as a missing one" do
      w = world()
      r = publish!(w, "1.0.0", zip(@v1), %{area: "secret", as: "marta"})
      decide(w, r.version_id, :approve)
      ask = fn cmd -> Diff.run(w.d, "luis", cmd, @agent_a) end
      cmd = %{area: "secret", name: "review-plans", from: "1.0.0", to: "1.0.0"}

      assert {:error, hidden} = ask.(cmd)
      assert {:error, missing} = ask.(%{cmd | name: "no-such-one"})
      assert hidden.code == :not_found and missing.code == :not_found
      assert String.replace(hidden.message, "review-plans", "no-such-one") == missing.message

      assert {:error, %{code: :not_found}} = ask.(%{id: r.skill_id, from: "1.0.0"})
    end

    test "SK40 a skill with nothing approved is not there for who does not review it" do
      w = world()
      publish!(w, "1.0.0", zip(@v1))

      assert {:error, %{code: :not_found, message: m}} = diff(w, "luis", @both)
      assert m == "Skill review-plans not found"
    end

    test "SK26 an archived skill follows the rule of get" do
      w = two(world())
      {:ok, _} = Archive.run(w.d, "marta", Map.put(@skill, :request_id, req()))

      assert {:error, %{code: :skill_archived}} = diff(w, "luis", @both)
      assert %{files: [_ | _]} = diff!(w, "marta", @both)
    end

    test "SK33 in a suspended network the comparison works and writes nothing" do
      w = two(world())
      :ok = NetworkStatusSubscriber.handle(%NetworkSuspended{network_id: "acme"}, w.d)
      assert %{files: [_ | _]} = diff!(w, "luis", @both)
    end

    test "SK33 forged arguments are refused, never raised" do
      w = two(world())

      for fields <- [
            %{from: %{}},
            %{from: 1, to: "1.0.0"},
            %{to: ["1.0.0"], from: "1.0.0"},
            Map.put(@both, :path, %{}),
            Map.put(@both, :agent, 3),
            Map.put(@both, :channel, 1),
            %{id: 5}
          ] do
        assert {:error, %{code: code}} = diff(w, "luis", fields), inspect(fields)
        assert is_atom(code)
      end
    end
  end

  describe "the network skill (SK33)" do
    test "SK33 is compared by name alone, and what setup gave counts as received" do
      w = world()
      {:ok, skill} = Skill.system(%{id: "skill_net", name: "acme-net", by: "system", at: now()})

      w.d.uow.in_area(w.d.scope, skill.area, fn tx ->
        :ok = w.d.skills.save(tx, skill)
        :ok = w.d.skills.save_version(tx, system_version("1.0.0", "# Net\nold\n"))
      end)

      {:ok, _} = Setup.run(w.d, "luis", %{}, @agent_b)

      w.d.uow.in_area(w.d.scope, skill.area, fn tx ->
        first = w.d.skills.get_version(tx, "skillv_1.0.0")
        {:ok, retired} = SkillVersion.retire(first, "boss", now(), "old")
        :ok = w.d.skills.save_version(tx, retired)
        :ok = w.d.skills.save_version(tx, system_version("1.1.0", "# Net\nnew\n"))
      end)

      ask = fn who -> Diff.run(w.d, who, %{name: "acme-net", from: "1.0.0"}, @agent_a) end

      assert {:ok, %{files: [%{path: "SKILL.md", lines: lines}]} = r} = ask.("luis")
      assert lines =~ "-old\n+new"
      refute Map.has_key?(r, :area)

      assert {:ok, %{restricted: _, files: [%{change: :changed} = f]}} = ask.("ana")
      refute Map.has_key?(f, :lines)
      assert {:ok, %{files: [%{lines: _}]}} = ask.("boss")
    end

    defp now, do: ~U[2026-12-20 09:00:00Z]

    defp system_version(number, text) do
      {:ok, v} =
        SkillVersion.system_version(%{
          id: "skillv_#{number}",
          skill_id: "skill_net",
          version: number,
          notes: "Core",
          text: text,
          by: "system",
          at: now()
        })

      v
    end
  end

  describe "packages that are not listed or not compared (SK34, SK35)" do
    defp against(second) do
      w = world()
      release!(w, "1.0.0", zip(@v1))
      release!(w, "1.1.0", second)
      w
    end

    test "SK35 a zip beyond 50 MB or 2,000 files, or with a path twice, is refused saying which" do
      bomb = Zip.deflate(:binary.copy(<<0>>, 60 * 1024 * 1024))

      for {second, code, said} <- [
            {Zip.zip([{"b", "", raw: bomb, usize: 10, crc: 0}]), :package_too_large, "50 MB"},
            {Zip.zip(for i <- 1..2001, do: {"f#{i}", "", method: 0}), :package_too_large,
             "2000 files"},
            {Zip.zip([{"a", "1"}, {"a", "2"}]), :package_repeated_path, "same path"}
          ] do
        w = against(second)
        assert {:error, %{code: ^code, message: message}} = diff(w, "luis", @both)
        assert message =~ said and message =~ "1.1.0"
      end
    end

    test "SK34 a broken zip, an encrypted one and a tar.gz say only that the package changed" do
      for {second, said} <- [
            {"PK\x03\x04 broken", "damaged"},
            {Zip.zip([{"a", "x", flags: 1}]), "encrypted"},
            {:zlib.gzip("a tar"), "only zip"}
          ] do
        r = diff!(against(second), "luis", Map.put(@both, :path, "SKILL.md"))
        assert %{changed: true, files: [], not_listed: why} = r
        assert why =~ said and why =~ "1.1.0" and why =~ "sha256"
        refute Map.has_key?(r, :marks)
      end
    end

    test "SK37 a path out of the folder is marked and nothing is written to disk" do
      name = "evil-#{System.unique_integer([:positive])}"
      # the trace does see a call to the file system
      assert {_, [_ | _]} = file_calls(fn -> File.exists?(name) end)
      w = against(Zip.zip([{"../../#{name}", "x\n"}, {"/tmp/#{name}", "y\n"}]))

      {r, calls} = file_calls(fn -> diff!(w, "luis", @both) end)

      assert r.marks.outside == ["../../#{name}", "/tmp/#{name}"]
      assert calls == []

      for dir <- [".", "..", "../..", System.tmp_dir!(), "/tmp"] do
        refute File.exists?(Path.join(dir, name))
      end
    end

    # every call of this process to the file system while `fun` runs
    defp file_calls(fun) do
      me = self()
      tracer = spawn_link(fn -> collect([]) end)
      for m <- [:file, :prim_file], do: :erlang.trace_pattern({m, :_, :_}, true, [])
      :erlang.trace(me, true, [:call, {:tracer, tracer}])
      result = fun.()
      :erlang.trace(me, false, [:call])
      ref = :erlang.trace_delivered(me)
      receive do: ({:trace_delivered, ^me, ^ref} -> :ok)
      send(tracer, {:calls, me})
      receive do: ({:calls, calls} -> {result, calls})
    end

    defp collect(calls) do
      receive do
        {:trace, _, :call, {m, f, a}} -> collect([{m, f, length(a)} | calls])
        {:calls, to} -> send(to, {:calls, Enum.reverse(calls)})
      end
    end
  end

  describe "cut answers (SK41)" do
    test "SK41 two texts of 20,000 lines all different answer in under 2 seconds, saying so" do
      a = Enum.map_join(1..20_000, &"old #{&1}\n")
      b = Enum.map_join(1..20_000, &"new #{&1}\n")
      w = world()
      release!(w, "1.0.0", zip([{"SKILL.md", a}]))
      release!(w, "1.1.0", zip([{"SKILL.md", b}]))

      {micro, r} = :timer.tc(fn -> diff!(w, "luis", @both) end)

      assert micro < 2_000_000
      assert [%{cut: cut}] = r.files
      assert cut =~ "Lines not shown"
    end

    test "SK41 the list stays whole, path gives one file and an unknown path is refused" do
      big = Enum.map_join(1..1500, &"#{&1} #{String.duplicate("z", 60)}\n")
      w = world()
      release!(w, "1.0.0", zip([{"a", "x"}]))
      release!(w, "1.1.0", zip([{"a", "x"}, {"b", big}, {"c", big}, {"d", "d\n"}]))

      r = diff!(w, "luis", @both)
      assert Enum.map(r.files, & &1.path) == ["b", "c", "d"]
      assert Enum.all?(r.files, &(&1.added > 0))
      assert Enum.all?(r.files, &(&1.cut =~ "path"))

      assert [%{path: "d", lines: "@@ -0,0 +1,1 @@\n+d"}] =
               diff!(w, "luis", Map.put(@both, :path, "d")).files

      assert {:error, %{code: :not_found}} = diff(w, "luis", Map.put(@both, :path, "nope"))
      assert {:error, %{code: :not_found}} = diff(w, "luis", Map.put(@both, :path, "a"))
    end

    test "SK41 notes, reasons and arguments are bounded too" do
      w = world()
      release!(w, "1.0.0", zip([{"SKILL.md", "a"}]))
      long = "a" <> String.duplicate("\u0301", 100_000)
      r = publish!(w, "1.1.0", zip([{"SKILL.md", "b"}]), %{notes: long})
      decide(w, r.version_id, :approve)

      assert %{to: %{notes: notes}} = diff!(w, "luis", @both)
      assert length(String.to_charlist(notes)) <= 2001

      for fields <- [%{from: long}, %{to: long, from: "1.0.0"}, Map.put(@both, :path, long)] do
        assert {:error, %{message: message}} = diff(w, "luis", fields)
        assert byte_size(message) < 500
      end
    end

    test "SK33 a zip of Finder against a plain one changes only its forks" do
      w = world()
      release!(w, "1.0.0", zip([{"SKILL.md", "# Skill\nstep one\n"}], "skill-0.9.0"))
      release!(w, "1.1.0", Tejente.Knowledge.Test.ToolZips.bytes(:ditto))

      assert diff!(w, "luis", @both).files |> Enum.map(&{&1.path, &1.change}) == [
               {"__MACOSX/._SKILL.md", :added},
               {"__MACOSX/._scripts", :added},
               {"__MACOSX/scripts/._envío.sh", :added},
               {"scripts/envío.sh", :added}
             ]
    end

    test "SK37 a script with a known extension, one with only #! and an invisible character" do
      w = world()
      release!(w, "1.0.0", zip([{"SKILL.md", "a"}]))

      release!(
        w,
        "1.1.0",
        zip([{"SKILL.md", "a\u200Bb"}, {"tool.py", "1"}, {"run", "#!/bin/sh\n"}])
      )

      marks = diff!(w, "luis", @both).marks
      assert Enum.sort(marks.scripts) == ["run", "tool.py"]
      assert marks.invisible == ["SKILL.md"]
    end
  end
end
