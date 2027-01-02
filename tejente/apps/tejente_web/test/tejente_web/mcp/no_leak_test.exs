defmodule TejenteWeb.Mcp.NoLeakTest do
  # SPRINT-034: the no-leak battery, over MCP, in networks of simulation made by this test (never Laura's).
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers
  alias Tejente.Networks.Memberships.Application.ResolveMember
  alias TejenteWeb.{Composition, Diagrams}
  alias TejenteWeb.Test.NoLeakWorld, as: World

  defmodule ControlledClock do
    @moduledoc false
    @behaviour Tejente.Knowledge.Shared.Domain.Ports.Clock
    @key {__MODULE__, :now}

    # each reading is a microsecond later than the one before, so that what is created is ordered by
    # creation in both worlds, never by its random id
    @impl true
    def now(_scope) do
      {now, ticks} = :persistent_term.get(@key)
      DateTime.add(now, :atomics.add_get(ticks, 1, 1), :microsecond)
    end

    def set(now), do: :persistent_term.put(@key, {now, :atomics.new(1, [])})
  end

  @now ~U[2026-12-18 10:00:00Z]

  @all ~w(publica comercial nominas direccion finanzas)
  @without_hidden ~w(publica comercial direccion)
  @hidden %{"finanzas" => "invisible", "nominas" => "invisible"}

  setup_all do
    real_connections()
    use_disk_vault()
    start_server()
  end

  setup do
    original = Application.get_env(:tejente_web, Composition)
    ControlledClock.set(@now)

    Application.put_env(
      :tejente_web,
      Composition,
      Keyword.put(original || [], :clock, ControlledClock)
    )

    on_exit(fn -> Application.put_env(:tejente_web, Composition, original || []) end)
  end

  defp report([]), do: ""

  # each differing answer as the paths that differ, so a leak is read at a glance
  defp report(differences) do
    Enum.map_join(differences, "\n", fn {label, a, b} ->
      "== #{label}\n" <> Enum.map_join(paths(a, b, "") |> Enum.take(6), "\n", &("    " <> &1))
    end) <> "\n\ndiffering: " <> Enum.map_join(differences, ", ", &elem(&1, 0))
  end

  defp paths(a, a, _at), do: []

  defp paths(%{} = a, %{} = b, at),
    do:
      (Map.keys(a) ++ Map.keys(b))
      |> Enum.uniq()
      |> Enum.flat_map(&paths(a[&1], b[&1], "#{at}.#{&1}"))

  defp paths(a, b, at) when is_list(a) and is_list(b) and length(a) == length(b),
    do:
      Enum.zip(a, b)
      |> Enum.with_index()
      |> Enum.flat_map(fn {{x, y}, i} -> paths(x, y, "#{at}[#{i}]") end)

  defp paths(a, b, at), do: ["#{at}: #{brief(a)} | #{brief(b)}"]

  defp brief(v), do: inspect(v, limit: 6, printable_limit: 90) |> String.slice(0, 220)

  defp same!(a, b) do
    differences = World.differences(a, b)
    assert differences == [], report(differences)
  end

  test "every tool of the server is in the battery", %{port: port} do
    w = World.build(port, areas: ["publica"])

    %{message: %{"result" => %{"tools" => tools}}} =
      rpc(port, w.tokens["boss"], w.network, "tools/list")

    served = MapSet.new(tools, & &1["name"])
    called = w |> World.refs() |> World.calls() |> MapSet.new(&elem(&1, 1))
    assert MapSet.difference(served, called) == MapSet.new()
  end

  test "MC37 the events of the battery do say something to who sees the area", %{port: port} do
    w = World.build(port, areas: @all, visibility: @hidden, content: %{pub: :full, fin: :full})
    refs = World.refs(w)

    followed =
      for {label, "events/poll" = method, args} <- World.calls(refs),
          label in ["events workflow finanzas", "events workflow case finanzas"],
          do: {World.as(w, "boss", method, args), World.as(w, "asker", method, args)}

    assert [_, _] = followed

    for {boss, asker} <- followed do
      assert %{error?: false, body: %{"events" => [_ | _]}} = boss
      assert %{error?: true} = asker
    end
  end

  # without it the two catch_up of the battery could both say "no changes" and compare nothing
  test "CH9 the catch_up of the battery does tell changes, and none of a hidden area",
       %{port: port} do
    w = World.build(port, areas: @all, visibility: @hidden, content: %{pub: :full, fin: :full})

    assert %{"top" => [_ | _] = told} = World.ok(World.as(w, "asker", "catch_up", %{}))
    assert w.ids["pub_claim"] in Enum.map(told, & &1["id"])
    refute w.ids["fin_claim"] in Enum.map(told, & &1["id"])
  end

  # What was there before the period: saved long ago, so that what happens now has a state to be compared
  # with, and the answer carries texts before, reasons and causes.
  defp age(w) do
    Tejente.Knowledge.Shared.Infrastructure.Repo.query!(
      "UPDATE knowledge.claim_states SET recorded_at = $2 WHERE network_id = $1",
      [w.network, DateTime.add(@now, -30 * 86_400)]
    )

    w
  end

  defp boss!(w, tool, args),
    do: World.ok(World.as(w, "boss", tool, Map.put(args, "requestId", unique("n"))))

  defp decide!(w, id, action, reason),
    do:
      boss!(w, "decide", %{"ids" => [id], "action" => action, "reason" => reason})
      |> tap(&assert %{"results" => [%{"ok" => true}]} = &1)

  defp move!(w, id, area),
    do:
      boss!(w, "move_claim", %{"id" => id, "area" => area, "reason" => "It belongs in #{area}."})

  defp rewrite!(w, area, id, text) do
    source = %{"location" => "drive://#{area}", "excerpt" => text}

    args = %{
      "type" => "change",
      "about" => id,
      "area" => area,
      "text" => text,
      "source" => source
    }

    assert %{"claimId" => _} = boss!(w, "propose", args)
  end

  # claims of `publica`, older than the period, and what happens to each of them
  defp aged_world(port, hidden?) do
    content = if hidden?, do: %{pub: :claim, fin: :claim}, else: %{pub: :claim}
    visibility = Map.put(@hidden, "comercial", "discoverable")
    w = World.build(port, areas: @all, visibility: visibility, content: content)

    [changed, archived, base, dependent, moved, disputed, merged] =
      for text <- ~w(Changed Archived Base Dependent Moved Disputed Merged),
          do: World.publish(w, "publica", "#{text} rule of the public area.")

    link = %{"from" => dependent, "to" => base, "type" => "depends_on"}
    boss!(w, "link", link)

    # hidden ones that depend on a public one: the cascade reaches them, unseen
    secret =
      if hidden? do
        secret = World.publish(w, "finanzas", "A money rule that relies on the public base.")
        boss!(w, "link", %{"from" => secret, "to" => base, "type" => "depends_on"})
        secret
      end

    # a public one merges into one `asker` does not see, there in both worlds
    target = World.publish(w, "finanzas", "The money rule the public one is merged into.")

    # hidden ones a public one depends on, or is told to be replaced by
    unseen =
      if hidden? do
        unseen = World.publish(w, "finanzas", "A money base the public dependent relies on.")
        boss!(w, "link", %{"from" => dependent, "to" => unseen, "type" => "depends_on"})
        unseen
      end

    # `asker` reads `comercial` too, where one of them goes
    World.grant(w, "comercial")
    age(w)
    rewrite!(w, "publica", changed, "Changed rule of the public area, now stricter.")
    # one that names no claim at all is told as one that names a hidden claim
    decide!(w, archived, "archive", "Replaced by #{unseen || "claim_nowhere"}.")
    # the hidden cause first: the last save of the dependent is the same in both worlds
    if unseen, do: decide!(w, unseen, "archive", "Closed.")
    decide!(w, base, "archive", "Replaced.")

    boss!(w, "decide", %{
      "ids" => [merged],
      "action" => "merge",
      "mergeInto" => target
    })
    |> tap(&assert %{"results" => [%{"ok" => true}]} = &1)

    move!(w, moved, "comercial")
    boss!(w, "dispute", %{"id" => disputed, "type" => "doubtful", "reason" => "Says who?"})

    if secret do
      rewrite!(w, "finanzas", w.ids["fin_claim"], "The money rule, rewritten.")
      move!(w, secret, "nominas")
      decide!(w, w.ids["fin_claim"], "archive", "Closed.")
    end

    {w, Enum.reject([target, unseen, secret], &is_nil/1)}
  end

  test "CH9 NL1 what changed in older claims is the same with and without what is hidden", %{
    port: port
  } do
    [{with_hidden, unseen}, {without, _}] = Enum.map([true, false], &aged_world(port, &1))
    looks = &String.starts_with?(&1, "catch_up")

    # there is something to compare: each kind, with its text before, reason and causes
    told = World.ok(World.as(with_hidden, "asker", "catch_up", %{}))["top"]

    assert told |> Enum.map(& &1["change"]) |> Enum.uniq() |> Enum.sort() ==
             ~w(archived changed disputed in_doubt moved)

    assert Enum.any?(told, & &1["textBefore"])
    assert Enum.any?(told, & &1["causes"])
    assert Enum.count(told, & &1["reason"]) >= 3
    # a cause, a merge and a reason that point at what is hidden are there to be told wrong
    assert length(unseen) == 3
    for id <- unseen, do: refute(Jason.encode!(told) =~ ~r/#{id}(?![0-9A-Za-z_-])/)

    same!(World.run(with_hidden, looks), World.run(without, looks))
  end

  test "NL1 what hangs hidden from a case the actor reads is not there, and is not found", %{
    port: port
  } do
    w = World.build(port, areas: @all, visibility: @hidden, content: %{pub: :full, fin: :full})
    case_id = w.ids["pub_case"]
    get = %{"action" => "case-get", "id" => case_id}
    hung = fn who -> World.ok(World.as(w, who, "workflow", get))["attachments"] end

    hidden =
      for key <- ~w(claim doc pointer work gap entity), do: w.ids["fin_#{key}"]

    assert Enum.all?(hidden, &(&1 in Enum.map(hung.("boss"), fn a -> a["id"] end)))
    assert Enum.map(hung.("asker"), & &1["id"]) -- hidden == Enum.map(hung.("asker"), & &1["id"])

    # the actor reads the public ones and may hang from the case: what follows is not a refusal of the key
    assert w.ids["pub_work"] in Enum.map(hung.("asker"), & &1["id"])

    for {type, key} <- [{"work", "work"}, {"gap", "gap"}, {"entity", "entity"}],
        action <- ~w(case-attach case-detach) do
      args = %{
        "action" => action,
        "requestId" => unique("n"),
        "id" => case_id,
        "target" => %{"type" => type, "id" => w.ids["fin_#{key}"]}
      }

      assert %{error?: true, body: %{"error" => %{"code" => "link_not_found"}}} =
               World.as(w, "asker", "workflow", args)
    end

    assert length(hung.("boss")) == 12
  end

  test "EN37 NL1 a work in progress of an area the actor does not see gives no notice, nor takes a place",
       %{
         port: port
       } do
    before = Application.get_env(:tejente_knowledge, :overrides)

    on_exit(fn ->
      if before,
        do: Application.put_env(:tejente_knowledge, :overrides, before),
        else: Application.delete_env(:tejente_knowledge, :overrides)
    end)

    overrides = (before || []) |> Map.new() |> Map.put(:entity_work_notice, true)
    Application.put_env(:tejente_knowledge, :overrides, overrides)

    world = fn content, held ->
      World.build(port, areas: @all, visibility: @hidden, content: content, held: held)
    end

    # two hidden ones, newer than the public one: they would fill the two places of the notice
    with_hidden = world.(%{pub: :full, fin: :full, nom: :full}, [:pub, :fin, :nom])
    without = world.(%{pub: :full}, [:pub])

    told = fn who, text ->
      args = %{"action" => "search", "text" => text}
      World.ok(World.as(with_hidden, who, "entity", args))["worksInProgress"]["works"]
    end

    # there is something to hide, and something to tell
    assert [%{"area" => "publica"}] = told.("asker", "Lighthouse Ledger")
    assert [%{"area" => "publica"}] = told.("asker", "Ledger")
    assert told.("asker", "Quetzal Ledger") == nil

    entity = &String.starts_with?(&1, "entity")
    same!(World.run(with_hidden, entity), World.run(without, entity))
  end

  test "DE19 NL1 who decides without seeing gets the same answer with and without what is hidden",
       %{
         port: port
       } do
    delegations = [%{"to" => "asker", "actions" => ["approve", "renew", "archive"]}]

    world = fn content ->
      World.build(port,
        areas: @all,
        visibility: @hidden,
        delegations: delegations,
        content: content,
        links: [{:fin, :pub}, {:res, :pub}]
      )
    end

    with_hidden = world.(%{pub: :full, fin: :full, res: :claim})
    without = world.(%{pub: :full})

    # what the owner of the hidden areas, who sees them, reads on them
    causes = fn w ->
      for zone <- ~w(fin res) do
        get = %{"id" => w.ids["#{zone}_claim"]}
        %{"causes" => causes} = World.ok(World.as(w, "boss", "get_claim", get))
        Enum.map(causes, & &1["origin"])
      end
    end

    answers = fn w ->
      for {action, dry_run} <- [
            {"renew", true},
            {"archive", true},
            {"archive", false},
            {"undo", true},
            {"undo", false}
          ] do
        args = %{
          "requestId" => unique("n"),
          "ids" => [w.ids["pub_claim"]],
          "action" => action,
          "dryRun" => dry_run
        }

        args = if action == "renew", do: args, else: Map.put(args, "reason", "Obsolete.")
        body = World.ok(World.as(w, "asker", "decide", args))
        assert [%{"ok" => true, "notice" => _, "byArea" => by_area} = item] = body["results"]

        # the archive did reach them, though nobody said so
        if w.ids == with_hidden.ids and action == "archive" and not dry_run,
          do: assert(causes.(w) == [["archive"], ["archive"]])

        {action, dry_run, by_area, tl(item["effects"])}
      end
    end

    # nothing but the hidden claims depends on it: with them or without, the same
    assert answers.(with_hidden) == answers.(without)

    # and the undo reached them too: they are clean again
    assert causes.(with_hidden) == [[], []]
  end

  # the battery's `asker` may not merge anywhere, so it is refused before the survivor is looked at
  test "ME3 NL1 who may merge is answered the same about a hidden survivor and none", %{
    port: port
  } do
    world = fn content ->
      World.build(port,
        areas: @all,
        visibility: @hidden,
        delegations: [%{"to" => "asker", "actions" => ["merge"]}],
        content: content
      )
    end

    with_hidden = world.(%{pub: :full, fin: :claim, nom: :claim})
    without = world.(%{pub: :full})
    merges = &(&1 =~ ~r/^decide (dryRun )?merge into claim (finanzas|nominas)$/)

    answers = World.run(with_hidden, merges)
    assert length(answers) == 4

    for {label, answer} <- answers do
      assert %{"body" => %{"results" => [%{"error" => %{"code" => "not_found"}}]}} = answer, label
    end

    same!(answers, World.run(without, merges))
  end

  test "NL1 WK38 what a work waits for unseen tells only waitingOnHidden, however much it is", %{
    port: port
  } do
    opts = [areas: @all, visibility: @hidden, content: %{pub: :full, fin: :full, nom: :full}]

    # one hidden work, or two of two areas
    one = World.build(port, [waits: [:fin]] ++ opts)
    two = World.build(port, [waits: [:fin, :nom]] ++ opts)
    none = World.build(port, [waits: []] ++ opts)

    reject = fn w, zone ->
      World.ok(
        World.as(w, "boss", "work", %{
          "action" => "close",
          "requestId" => unique("n"),
          "id" => w.ids["#{zone}_work"],
          "outcome" => "rejected",
          "reason" => "Not this year."
        })
      )
    end

    get = fn w, who ->
      World.ok(World.as(w, who, "work", %{"action" => "get", "id" => w.ids["pub_wait"]}))
    end

    # who sees the areas reads them; `asker` only that there is something
    assert [_] = get.(one, "boss")["dependsOn"]
    assert [_, _] = get.(two, "boss")["dependsOn"]
    assert %{"waiting" => true, "waitingOnHidden" => true, "dependsOn" => []} = get.(two, "asker")

    # the one exception to ADR-071: these two fields, and nothing else
    assert %{"waiting" => false} = plain = get.(none, "asker")
    refute Map.has_key?(plain, "waitingOnHidden")

    comparable = fn w, body ->
      body
      |> Map.drop(["waiting", "waitingOnHidden"])
      |> World.normalize(w, %{w.ids["pub_wait"] => "<wait>"})
      |> Map.update!("history", &length/1)
    end

    assert comparable.(one, get.(one, "asker")) == comparable.(none, plain)
    # the reads about it, before anything starts it
    looks = &(&1 in ["work get waiting", "work search", "work search waiting", "pending"])
    same!(World.run(one, looks), World.run(two, looks))

    # both are rejected in one, the only one in the other: told once, with the same words
    for w <- [one, two], do: reject.(w, :fin)
    reject.(two, :nom)

    inbox = fn w ->
      World.as(w, "asker", "handoff", %{"action" => "inbox"})
      |> World.normalize(w, %{w.ids["pub_wait"] => "<wait>"})
    end

    assert inspect(inbox.(one)) =~ "algo que no puedes ver"
    refute inspect(inbox.(one)) =~ World.word(:fin)
    assert inbox.(one) == inbox.(two)
    same_waiting!(one, two)
  end

  # With more than one handoff, the cursor of a page of the inbox holds a random id, and the picture of
  # `pending` changes with the ids it is drawn from: of these two, what the page says but its cursor and the
  # words the picture draws are compared.
  defp same_waiting!(one, two) do
    unexpected =
      World.run(one)
      |> World.differences(World.run(two))
      |> Enum.reject(fn
        {"pending diagram", _, _} -> true
        {"handoff inbox page", a, b} -> without_cursor(a) == without_cursor(b)
        _ -> false
      end)

    assert unexpected == [], report(unexpected)
    drawn = pending_words(one, %{})
    assert drawn =~ "Publish the #{World.word(:pub)} page"
    refute drawn =~ World.word(:fin)
    assert drawn == pending_words(two, %{})
  end

  defp without_cursor(answer), do: update_in(answer["body"], &Map.delete(&1, "nextCursor"))

  test "NL1 with and without a claim in an invisible area the answers are identical", %{
    port: port
  } do
    base = %{pub: :full, com: :full, dir: :claim}

    # the owner asks about `finanzas` in both (with its claim he is answered), and a chain of links goes
    # through it: `publica` depends on it and it depends on another claim of `publica`
    opts = [
      areas: @all,
      visibility: Map.put(@hidden, "comercial", "discoverable"),
      asked: [:fin],
      links: [pub: :fin, fin: :far]
    ]

    base = Map.put(base, :far, :claim)

    with_claim = World.build(port, [content: Map.put(base, :fin, :claim)] ++ opts)
    without = World.build(port, [content: base] ++ opts)

    # the chain is there for who reads it, and not even a count of it for who does not
    args = %{"from" => with_claim.ids["pub_claim"], "to" => with_claim.ids["far_claim"]}
    assert [_] = World.ok(World.as(with_claim, "boss", "paths", args))["paths"]

    assert %{"paths" => [], "hiddenPaths" => 0} =
             World.ok(World.as(with_claim, "asker", "paths", args))

    same!(World.run(with_claim), World.run(without))
  end

  test "NL1 a phase of an area the actor does not see answers as a phase that does not exist", %{
    port: port
  } do
    w =
      World.build(port,
        areas: @all,
        visibility: @hidden,
        content: %{pub: :full, fin: :full}
      )

    for {tool, args} <- [
          {"pending", %{}},
          {"pending", %{"summary" => true}},
          {"work", %{"action" => "search"}}
        ] do
      ask = fn zone ->
        World.as(w, "asker", tool, Map.put(args, "phase", "#{World.word(zone)} draft"))
        |> World.normalize(w)
      end

      assert ask.(:fin) == ask.(:nom), tool
    end

    # the world does hold what is hidden: its owner is told of the phase and of the stuck case
    boss = fn tool, args -> World.ok(World.as(w, "boss", tool, args)) end

    # the works of the case started by hand and of the one the form of the area opened
    assert %{"total" => 2} =
             boss.("work", %{"action" => "search", "phase" => "#{World.word(:fin)} draft"})

    assert %{"totals" => %{"total" => 1}} = boss.("pending", %{"types" => ["case"]})
  end

  test "OG7 searches answered only from an invisible area do not move the onboarding guide", %{
    port: port
  } do
    # the only thing anybody got answered is in `finanzas`
    opts = [areas: @all, visibility: @hidden, asked: [:fin]]
    with_claim = World.build(port, [content: %{fin: :claim}] ++ opts)
    without = World.build(port, [content: %{}] ++ opts)

    guide = &World.ok(World.as(&1, &2, "onboarding", %{"action" => "guide"}))

    assert %{"next" => "second_person"} = guide.(with_claim, "boss")
    assert guide.(with_claim, "asker") == guide.(without, "asker")
  end

  test "NL2 an invisible area with everything in it answers as an area that was never there", %{
    port: port
  } do
    content = %{pub: :full, com: :full, dir: :claim, fin: :full, nom: :full}
    visibility = Map.put(@hidden, "comercial", "discoverable")

    opts = [content: content, visibility: visibility, asked: [:pub, :com, :dir, :fin, :nom]]
    hidden = World.build(port, [areas: @all] ++ opts)
    absent = World.build(port, [areas: @without_hidden] ++ opts)

    same!(World.run(hidden), World.run(absent))
  end

  # the only answers where being a door may show. A sub-area with no visibility of its own takes the level of
  # its parent (RP14), so `direccion`, under `comercial`, is a door too.
  @doors [
    "list_areas",
    "list_areas root comercial",
    "list_areas root direccion",
    # the map as a picture draws the door too (DG14); NL4 holds it identical whatever the area holds
    "list_areas diagram",
    "list_areas diagram root comercial",
    "list_areas diagram root direccion",
    "report_gap suggested comercial",
    "report_gap same as gap comercial",
    "report_gap same as claim comercial",
    "report_gap suggested direccion",
    "report_gap same as gap direccion",
    "report_gap same as claim direccion",
    "access request direccion"
  ]

  # who_knows shows the door a search would, and sends the gap to its owner: the people, the claims that
  # answer and the owner of the closest claims do not change (WN6)
  defp only_a_door?(label, %{"body" => a} = x, %{"body" => b} = y) when is_map_key(a, "people"),
    do:
      label =~ "who_knows" and x["error?"] == y["error?"] and
        Map.drop(a, ["doors", "gap"]) == Map.drop(b, ["doors", "gap"]) and
        Enum.all?(a["doors"] || [], &(&1["area"] in ~w(comercial direccion))) and
        gap_to_door?(a, b)

  # a search may show a door where it would not without one; its results and outcome do not change
  defp only_a_door?(label, %{"body" => a} = x, %{"body" => b} = y),
    do:
      label =~ "search" and is_list(a["results"]) and x["error?"] == y["error?"] and
        Map.drop(a, ["doors", "guidance"]) == Map.drop(b, ["doors", "guidance"]) and
        Enum.all?(a["doors"] || [], &(&1["area"] in ~w(comercial direccion)))

  # FM14 (ADR-150): `list` gives every member the published form of a discoverable area, and that only: at most
  # one more entry per area, the published one of the world by id and name, with nothing else in it. The rest of
  # the answer, `nextCursor` included, is the same.
  @listed_forms [
    %{"area" => "comercial", "id" => "<com_formpub>", "name" => "Zurbaran form"},
    %{"area" => "direccion", "id" => "<dir_formpub>", "name" => "Narwhal form"}
  ]

  defp only_a_published_form?(
         "form list" <> _,
         %{"body" => %{"forms" => forms} = a} = x,
         %{"body" => %{"forms" => others} = b} = y
       ) do
    added = forms -- others

    added == Enum.uniq(added) and added -- @listed_forms == [] and forms -- added == others and
      Map.delete(a, "forms") == Map.delete(b, "forms") and
      Map.delete(x, "body") == Map.delete(y, "body")
  end

  defp only_a_published_form?(_label, _a, _b), do: false

  defp gap_to_door?(%{"gap" => same}, %{"gap" => same}), do: true

  defp gap_to_door?(%{"gap" => %{} = a, "doors" => [%{"area" => door} | _]}, %{"gap" => %{} = b}),
    do: a["area"] == door and without_area(a) == without_area(b)

  defp gap_to_door?(a, b), do: a["gap"] == b["gap"]

  defp without_area(gap) do
    gap = Map.drop(gap, ["area", "assignedTo"])

    if report = gap["reportGap"],
      do: Map.put(gap, "reportGap", Map.delete(report, "suggestedArea")),
      else: gap
  end

  test "NL3 a discoverable area shows its door and nothing else", %{port: port} do
    content = %{pub: :full, com: :full, dir: :claim}

    build =
      &World.build(port,
        areas: @all,
        content: Map.put(content, :far, :claim),
        visibility: Map.put(@hidden, "comercial", &1),
        asked: [:pub, :com, :dir],
        links: [pub: :com, com: :far]
      )

    door = World.run(build.("discoverable"))
    invisible = World.run(build.("invisible"))

    differences = World.differences(door, invisible)

    unexpected =
      Enum.reject(differences, fn {label, a, b} ->
        label in @doors or only_a_door?(label, a, b) or only_a_published_form?(label, a, b)
      end)

    assert unexpected == [], report(unexpected)

    # and what shows in those is the area, its owner and that there is something
    for {label, answer} <- door do
      text = JSON.encode!(answer)

      refute text =~ "<com_claim>" and not (label =~ "comercial"),
             "#{label} names a claim: #{text}"

      for d <- answer["body"]["doors"] || [] do
        assert Map.keys(d) -- ~w(area description notice owner visibility) == [], label
      end

      if label == "list_areas" do
        entry = Enum.find(answer["body"]["areas"], &(&1["id"] == "comercial"))
        assert Map.keys(entry) -- ~w(id parent level owner description visibility) == []
      end
    end
  end

  test "NL4 what a discoverable area holds changes nothing but the door", %{port: port} do
    visibility = Map.put(@hidden, "comercial", "discoverable")

    build =
      &World.build(port,
        areas: @all,
        content: Map.put(&1, :far, :claim),
        visibility: visibility,
        asked: [:pub, :com],
        links: [pub: :com, com: :far]
      )

    full = World.run(build.(%{pub: :full, com: :full}))
    empty = World.run(build.(%{pub: :full}))

    differences = World.differences(full, empty)

    # a door appears only where something would answer (DS4): the rest of the answer is the same
    unexpected =
      Enum.reject(differences, fn {label, a, b} ->
        only_a_door?(label, a, b) or only_a_published_form?(label, a, b)
      end)

    assert unexpected == [], report(unexpected)
  end

  # the battery asks by id for the draft of a hidden area only: the published one answers who does not see it,
  # which is meant (FM13), so what it answers is pinned here instead of compared
  test "NL1 FM13 the published form of an invisible area gives who sends its fields and nothing else",
       %{
         port: port
       } do
    w = World.build(port, areas: @all, visibility: @hidden, content: %{fin: :full, nom: :full})

    for {zone, word} <- [fin: "Quetzal", nom: "Ocelot"] do
      id = w.ids["#{zone}_formpub"]

      assert World.ok(World.as(w, "asker", "form", %{"action" => "get", "id" => id})) == %{
               # FM33: the address of its page, made of the network and the id they asked with
               "address" => TejenteWeb.Endpoint.url() <> "/n/#{w.network}/forms/#{id}",
               "id" => id,
               "name" => "#{word} form",
               "fields" => [
                 %{
                   "key" => "note",
                   "label" => "#{word} note",
                   "type" => "short_text",
                   "required" => false
                 }
               ]
             }

      submit = %{
        "action" => "submit",
        "requestId" => unique("n"),
        "id" => id,
        "data" => %{"note" => "n"}
      }

      sent = World.ok(World.as(w, "asker", "form", submit))
      assert Enum.sort(Map.keys(sent)) == ~w(formId submissionId submittedAt)
      assert sent["formId"] == id
    end
  end

  @grant_pictures ["pending diagram", "pending diagram area comercial"]

  # What a concession on `comercial` must not open: an invisible sub-area, one of a narrower audience and a
  # claim for a role the actor does not have. The sub-area of a narrower audience takes the level of its
  # parent (RP14), so it stays a door: its search may say that something is there, and nothing else.
  test "NL5 with access to comercial nothing of what stays closed below it shows", %{port: port} do
    visibility = Map.put(@hidden, "comercial", "discoverable")
    areas = ~w(publica comercial ofertas nominas direccion)
    open = %{pub: :full, com: :full, ofe: :full, far: :claim}
    closed = %{nom: :full, dir: :full, res: :claim}

    build = fn content ->
      w =
        World.build(port,
          areas: areas,
          content: content,
          visibility: visibility,
          asked: [:pub, :com, :ofe, :nom, :dir, :res],
          links: [pub: :dir, dir: :far]
        )

      World.grant(w, "comercial")
      w
    end

    with_closed = build.(Map.merge(open, closed))
    without = build.(open)

    # the concession does read what it covers, the open sub-area included
    for zone <- [:com, :ofe] do
      id = with_closed.ids["#{zone}_claim"]
      assert %{error?: false} = World.as(with_closed, "asker", "get_claim", %{"id" => id})
    end

    for zone <- [:nom, :dir, :res] do
      id = with_closed.ids["#{zone}_claim"]
      assert %{error?: true} = World.as(with_closed, "asker", "get_claim", %{"id" => id})
    end

    differences = World.differences(World.run(with_closed), World.run(without))

    # The notice of the grant names the request by a random id, so the digest of a picture that draws it
    # differs between two worlds: for those, the words drawn are compared instead, ids aside (DG16).
    unexpected =
      Enum.reject(differences, fn {label, a, b} ->
        only_a_door?(label, a, b) or only_a_published_form?(label, a, b) or
          label in @grant_pictures
      end)

    assert unexpected == [], report(unexpected)

    for params <- [%{}, %{area: "comercial"}] do
      drawn = pending_words(with_closed, params)
      assert drawn =~ "Your access request <areq> to comercial was approved"
      assert drawn == pending_words(without, params)
    end
  end

  # what the pending picture of `asker` writes, with its ids named by their kind
  defp pending_words(w, params) do
    %{"id" => key_id} = World.ok(World.as(w, "asker", "whoami", %{}))
    user = user_id_of(w.network, "asker")
    {:ok, member} = ResolveMember.run(%{user_id: user, network: w.network})
    {:ok, key} = TejenteWeb.Listen.key(key_id, user, w.network)
    {:ok, config, _} = Composition.load_config(w.network)

    deps =
      Composition.deps(w.network, config,
        caller: Composition.caller(member, key),
        acting: {member.actor.id, key}
      )

    session = %{deps: deps, member_id: member.actor.id, actor: key, network: w.network}
    {:ok, sheet} = Diagrams.sheet(session, :pending, params, "en")

    ~r|<text[^>]*>(.*?)</text>|s
    |> Regex.scan(sheet.svg, capture: :all_but_first)
    |> Enum.map_join(" ", &hd/1)
    |> String.replace(~r/\b([a-z]+)_[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}/, "<\\1>")
  end

  # A concession leaves its own trace (the request, its grant and the notice to who asked); everything
  # else must be again what it was for whom never had it.
  @trace_of_a_grant [
    "whoami",
    "handoff inbox",
    "handoff inbox page",
    "access list",
    "access list comercial"
  ]

  defp take_grant_handoffs(w) do
    %{"handoffs" => handoffs} =
      World.ok(World.as(w, "asker", "handoff", %{"action" => "inbox"}))

    assert [_ | _] = handoffs

    for handoff <- handoffs do
      assert %{"anchor" => %{"type" => "access_request"}} = handoff

      World.ok(
        World.as(w, "asker", "handoff", %{
          "action" => "ack",
          "requestId" => unique("req"),
          "handoffId" => handoff["handoffId"]
        })
      )
    end
  end

  test "NL6 once the concession expires the battery without access holds again", %{port: port} do
    visibility = Map.put(@hidden, "comercial", "discoverable")
    content = %{pub: :full, com: :full, ofe: :full, nom: :claim, dir: :claim}
    areas = ~w(publica comercial ofertas nominas direccion finanzas)

    build = fn ->
      World.build(port,
        areas: areas,
        content: content,
        visibility: visibility,
        asked: [:pub, :com, :ofe, :nom, :dir]
      )
    end

    never = build.()
    expired = build.()
    World.grant(expired, "comercial", DateTime.add(@now, 3600))
    claim = %{"id" => expired.ids["com_claim"]}
    assert %{error?: false} = World.as(expired, "asker", "get_claim", claim)

    ControlledClock.set(DateTime.add(@now, 3601))
    assert %{error?: true} = World.as(expired, "asker", "get_claim", claim)

    # the handoff the network sent about the grant is its trace: taken, `pending` answers as to who never had it
    take_grant_handoffs(expired)

    differences = World.differences(World.run(expired), World.run(never))
    unexpected = Enum.reject(differences, fn {label, _, _} -> label in @trace_of_a_grant end)
    assert unexpected == [], report(unexpected)
  end
end
