defmodule TejenteWeb.Mcp.NoLeakDoorsTest do
  # SPRINT-034: the no-leak battery, over MCP, in networks of simulation made by this test (never Laura's).
  # This half: a door, or an access, shows only what it is for. The other one is `no_leak_areas_test.exs`.
  use TejenteWeb.Test.NoLeakCase, async: false

  alias Tejente.Networks.Memberships.Application.ResolveMember
  alias TejenteWeb.{Composition, Diagrams}

  @all ~w(publica comercial nominas direccion finanzas)
  @hidden %{"finanzas" => "invisible", "nominas" => "invisible"}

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
        label in @doors or only_a_door?(label, a, b)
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
    unexpected = Enum.reject(differences, fn {label, a, b} -> only_a_door?(label, a, b) end)

    assert unexpected == [], report(unexpected)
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
        only_a_door?(label, a, b) or label in @grant_pictures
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
end
