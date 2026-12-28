defmodule Tejente.Knowledge.UndoCausesTest do
  # SPRINT-141 (DE23): an archived claim comes back with the causes it would have had if it had never been
  # archived. Each case runs on two claims linked alike with the real `Link`: `c` is archived and undone,
  # `k` never is and is what `c` is compared with.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Claims.Application.{Decide, ExpireClaims}
  alias Tejente.Knowledge.Graph.Application.Link
  alias Tejente.Knowledge.Ingest.Application.{Ingest, RunImports}
  alias Tejente.Knowledge.Test.DryRunWorld, as: World
  alias Tejente.Knowledge.Test.InMemory.{Clock, ScriptedLlm}

  @area "building-solutions"

  defp decide!(w, cmd) do
    cmd = Map.merge(%{request_id: req(), reason: "Because."}, cmd)
    {:ok, %{results: [item]}} = Decide.run(w.d, "ana", cmd)
    assert item.ok, inspect(item)
    item
  end

  defp claim_in(w, name),
    do: World.claim_in(w, @area, "The #{name} is checked by the #{name} office.")

  defp depend(w, from, to) do
    cmd = %{request_id: req(), from: from, to: to, type: :depends_on}
    {:ok, _} = Link.run(w.d, "ana", cmd)
  end

  defp archive(w, id), do: decide!(w, %{ids: [id], action: :archive})
  defp undo(w, id), do: decide!(w, %{ids: [id], action: :undo})
  defp renew(w, id), do: decide!(w, %{ids: [id], action: :renew})
  defp merge(w, id, into), do: decide!(w, %{ids: [id], action: :merge, merge_into: into})

  defp new_version(w, id) do
    change =
      World.propose(w, "pedro",
        area: @area,
        type: :change,
        about: id,
        text: "Revised #{System.unique_integer([:positive])} of #{id}."
      )

    decide!(w, %{ids: [change], action: :approve})
  end

  defp expire(w, id) do
    now = Clock.now(w.d.scope)
    :ok = w.d.claims.save(tx(w.d), %{claim(w, id) | valid_until: now})
    Clock.set(w.env, DateTime.add(now, 1, :second))
    {:ok, %{expired: [^id]}} = ExpireClaims.run(w.d)
  end

  defp dispute(w, id), do: World.dispute(w, "pedro", id: id, type: :doubtful)
  defp dismiss(w, dispute), do: decide!(w, %{ids: [dispute], action: :approve})

  # an import of the same place with another document, as a real changed source
  defp change_source(w, id) do
    location = "drive://#{id}.txt"
    source = %{location: location, document_fingerprint: "before"}
    :ok = w.d.claims.save(tx(w.d), %{claim(w, id) | source: source})
    ScriptedLlm.respond(w.env, fn _ -> %{"claims" => []} end)
    file = %{content: "Another text.", name: "a.txt", media_type: "text/plain"}

    {:ok, _} =
      Ingest.run(w.d, "ana", %{
        request_id: req(),
        area: @area,
        source: %{location: location, file: file}
      })

    {:ok, _} = RunImports.run(w.d)
    assert [%{origin: :source_changed}] = claim(w, id).suspicion_causes
  end

  # `a` with the two claims that depend on it
  defp pair do
    w = setup()
    [a, c, k] = for name <- ~w(roof wall gutter), do: claim_in(w, name)
    depend(w, c, a)
    depend(w, k, a)
    %{w: w, a: a, c: c, k: k}
  end

  defp causes(w, id),
    do: claim(w, id).suspicion_causes |> Enum.map(&{&1.root, &1.origin, &1.ref}) |> Enum.sort()

  defp origins(w, id), do: for({root, origin, _} <- causes(w, id), do: {root, origin})

  # undoes the archive of `c`, which must then be as `k`, with these `{root, origin}`
  defp same_as_control(p, expected) do
    undo(p.w, p.c)
    assert causes(p.w, p.c) == causes(p.w, p.k)
    assert claim(p.w, p.c).state == claim(p.w, p.k).state
    assert Enum.sort(origins(p.w, p.c)) == Enum.sort(expected)
  end

  # `x`, suspect because `y`, which it depends on, changed
  defp suspect(w) do
    [x, y] = for name <- ~w(beam pillar), do: claim_in(w, name)
    depend(w, x, y)
    new_version(w, y)
    {x, y}
  end

  describe "what happens to what it depends on" do
    test "DE23 a change, an archive, an expiry and a dispute leave it as the one never archived" do
      for {step, origin} <- [
            {&new_version/2, :change},
            {&archive/2, :archive},
            {&expire/2, :expiry},
            {&dispute/2, :dispute},
            {&change_source/2, :source_changed}
          ] do
        p = pair()
        archive(p.w, p.c)
        step.(p.w, p.a)
        same_as_control(p, [{p.a, origin}])
      end
    end

    test "DE23 two versions bring both causes, and a new version of it does not lift its source's" do
      p = pair()
      archive(p.w, p.c)
      new_version(p.w, p.a)
      new_version(p.w, p.a)
      same_as_control(p, [{p.a, :change}, {p.a, :change}])

      p = pair()
      archive(p.w, p.c)
      change_source(p.w, p.a)
      new_version(p.w, p.a)
      same_as_control(p, [{p.a, :source_changed}, {p.a, :change}])
    end

    test "DE23 a renewal or a dismissed dispute lifts the cause, further down too" do
      for steps <- [
            [&new_version/2, &renew/2],
            [&new_version/2, &new_version/2, &renew/2],
            [&expire/2, &renew/2],
            [&change_source/2, &renew/2]
          ] do
        p = pair()
        archive(p.w, p.c)
        for step <- steps, do: step.(p.w, p.a)
        same_as_control(p, [])
      end

      p = pair()
      archive(p.w, p.c)
      dismiss(p.w, dispute(p.w, p.a))
      same_as_control(p, [])
    end

    test "DE23 the cause of a claim further down comes, also once the one between was renewed" do
      p = pair()
      base = claim_in(p.w, "slab")
      depend(p.w, p.a, base)
      archive(p.w, p.c)
      new_version(p.w, base)
      renew(p.w, p.a)
      same_as_control(p, [{base, :change}])
    end
  end

  describe "a link made while it was archived" do
    test "DE23 the cause it passes on stays after a renewal or a new version of the one that linked" do
      for {lift, own} <- [{&renew/2, []}, {&new_version/2, [:change]}],
          before? <- [true, false] do
        p = pair()
        early = before? && suspect(p.w)
        archive(p.w, p.c)
        {x, y} = early || suspect(p.w)
        depend(p.w, p.a, x)
        lift.(p.w, p.a)
        same_as_control(p, [{y, :change} | Enum.map(own, &{p.a, &1})])
      end
    end

    test "DE23 an expired, disputed or changed source is passed on the same way" do
      for {step, origin} <- [
            {&expire/2, :expiry},
            {&dispute/2, :dispute},
            {&change_source/2, :source_changed}
          ] do
        p = pair()
        x = claim_in(p.w, "beam")
        step.(p.w, x)
        archive(p.w, p.c)
        depend(p.w, p.a, x)
        renew(p.w, p.a)
        same_as_control(p, [{x, origin}])
      end
    end

    test "DE23 what was passed on is lifted by renewing its root or closing its dispute" do
      p = pair()
      {x, y} = suspect(p.w)
      archive(p.w, p.c)
      depend(p.w, p.a, x)
      renew(p.w, y)
      same_as_control(p, [])

      p = pair()
      x = claim_in(p.w, "beam")
      expire(p.w, x)
      archive(p.w, p.c)
      depend(p.w, p.a, x)
      renew(p.w, x)
      same_as_control(p, [])

      p = pair()
      x = claim_in(p.w, "beam")
      opened = dispute(p.w, x)
      archive(p.w, p.c)
      depend(p.w, p.a, x)
      dismiss(p.w, opened)
      same_as_control(p, [])
    end

    test "DE23 a cause the one that linked already held comes back to who had cleared it" do
      p = pair()
      [z, z2] = for name <- ~w(beam pillar), do: claim_in(p.w, name)
      expire(p.w, z)
      depend(p.w, p.a, z)
      depend(p.w, z2, z)
      renew(p.w, p.c)
      renew(p.w, p.k)
      archive(p.w, p.c)
      depend(p.w, p.a, z2)
      same_as_control(p, [{z, :expiry}])
    end
  end

  describe "what the history holds" do
    test "DE23 the events of deleted claims, with no data, do not stop an undo" do
      w = setup()
      id = Tejente.Knowledge.Test.UndoAfterPurge.build(w)
      undo(w, id)
      assert claim(w, id).state == :active
      assert claim(w, id).suspicion_causes == []
    end

    test "DE23 events with fields missing do not stop an undo" do
      w = setup()
      id = claim_in(w, "roof")
      base = claim_in(w, "slab")
      depend(w, id, base)
      archive(w, id)

      [event | _] = events = w.d.events.read(w.d.scope, %{}) |> Enum.to_list()

      bare =
        for {type, stream} <- [
              {"LinkCreated", "claim:#{id}"},
              {"ClaimsMerged", "claim:#{base}"},
              {"ClaimMarkedSuspect", "claim:#{base}"},
              {"SuspicionCleared", "claim:#{base}"},
              {"VersionApproved", "claim:#{base}"},
              {"ClaimRenewed", "claim:#{base}"},
              {"DisputeOpened", "dispute:gone"}
            ],
            data <- [%{}, %{purged: true}, nil] do
          %{
            event
            | id: "event_bare_#{System.unique_integer([:positive])}",
              type: type,
              stream: stream,
              data: data
          }
        end

      assert events != []
      :ok = w.d.uow.in_area(w.d.scope, @area, &w.d.events.append(&1, bare))

      undo(w, id)
      assert Enum.all?(claim(w, id).suspicion_causes, &(&1.root == base))
    end

    test "DE23 an expiry that a new version took back is not passed on by a later link" do
      p = pair()
      x = claim_in(p.w, "beam")
      expire(p.w, x)
      archive(p.w, p.c)
      new_version(p.w, x)
      depend(p.w, p.a, x)
      same_as_control(p, [])
    end

    test "DE23 what an undo gave a claim on its return was never passed down" do
      w = setup()
      [z, a, c, k] = for name <- ~w(slab roof wall gutter), do: claim_in(w, name)
      depend(w, a, z)
      depend(w, c, a)
      depend(w, k, a)
      archive(w, a)
      new_version(w, z)
      renew(w, c)
      renew(w, k)
      archive(w, c)
      undo(w, a)
      assert [%{root: ^z}] = claim(w, a).suspicion_causes
      same_as_control(%{w: w, c: c, k: k}, [])
    end
  end

  describe "a merge while it was archived" do
    test "DE23 what changed in a claim that was not below it does not come with the merge" do
      p = pair()
      [base, stranger] = for name <- ~w(slab beam), do: claim_in(p.w, name)
      depend(p.w, p.a, base)
      archive(p.w, p.c)
      new_version(p.w, stranger)
      merge(p.w, stranger, base)
      same_as_control(p, [])
    end

    test "DE23 what changed in one that was below it stays after it is merged away" do
      p = pair()
      [base, survivor] = for name <- ~w(slab beam), do: claim_in(p.w, name)
      depend(p.w, p.a, base)
      archive(p.w, p.c)
      new_version(p.w, base)
      renew(p.w, p.a)
      merge(p.w, base, survivor)
      same_as_control(p, [{base, :change}])
    end
  end
end
