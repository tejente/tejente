defmodule TejenteWeb.Test.NoLeakWorld do
  @moduledoc """
  The networks of simulation of the no-leak battery (SPRINT-034), made by the test that uses them, never a real
  one: the areas, what is in each of them (claims, entity, pointer, work, gaps, document, skill, handoff,
  subscription, workflow, case, questions asked) and every call of every MCP tool an actor without access makes against them.

  A new tool of the server has to be added to `calls/1`: the battery compares its list with `tools/list`.
  """
  import ExUnit.Assertions
  import TejenteWeb.Test.McpHelpers

  @networks ~w(networks.role.read networks.role.write networks.member.read networks.member.manage
               networks.area.manage)

  # where each kind of thing lives; the words of a zone appear nowhere else, so finding one is a leak
  @zones %{
    pub: %{area: "publica", word: "Lighthouse"},
    com: %{area: "comercial", word: "Zurbaran"},
    fin: %{area: "finanzas", word: "Quetzal"},
    nom: %{area: "nominas", word: "Ocelot"},
    dir: %{area: "direccion", word: "Narwhal"},
    ofe: %{area: "ofertas", word: "Ibis"},
    # a claim of `comercial` that only `role:director` reads
    res: %{area: "comercial", word: "Pangolin"},
    # a claim of `publica` that a chain of links reaches only through another zone
    far: %{area: "publica", word: "Falcon"}
  }

  def zones, do: @zones
  def word(zone), do: @zones[zone].word

  @doc "The words of a claim: nothing else in the network answers its question."
  # each zone repeats a common word its own number of times: no two claims tie in any ranking, so an order
  # that differs between two worlds is never a coin toss
  @weights %{pub: 1, com: 2, fin: 3, nom: 4, dir: 5, ofe: 6, res: 7, far: 8}

  def claim_text(zone),
    do:
      "#{word(zone)} " <>
        String.duplicate("wholesale ", @weights[zone]) <>
        "settlement #{zone} terms closes monthly."

  def question(zone), do: String.replace_suffix(claim_text(zone), ".", "?")
  # unlike one another, so that a question never joins the gap of another zone
  @gaps %{
    pub: "Lighthouse parking permit renewal?",
    com: "Zurbaran courier for overseas parcels?",
    fin: "Quetzal auditor hired next spring?",
    nom: "Ocelot bonus calculated how?",
    dir: "Narwhal retreat venue booked?",
    ofe: "Ibis leaflet printer chosen?",
    res: "Pangolin yacht leased where?"
  }

  def gap_question(zone), do: @gaps[zone]

  @doc """
  A new world. `opts`:

  * `areas`: the area ids to create (a zone without its area has no content either);
  * `content`: the zones that hold something: `:full` (everything) or `:claim` (only the claim);
  * `visibility`: `%{area => level}` set by the owner;
  * `asked`: zones the owner asks about, twice, whether or not they hold anything. Two worlds that are
    compared take the same ones: the log of what was asked is the same, only what exists differs;
  * `links`: `[{from, to}]` zones whose claims are linked (`from` depends on `to`), when both exist.
  * `delegations`: `[%{"to" => actor, "actions" => [action]}]` of `publica`: who may decide there without
    reading the rest.
  * `held`: the zones with a work in progress that names the entity of the zone, started by the owner
    (EN37): with the switch of the notice on, `entity search` says so to who sees it.
  * `waits`: a list of zones (SPRINT-144): a work of `publica` for `asker`, `pub_wait`, is made to wait for the
    work of each of them.
  """
  def build(port, opts) do
    areas = Keyword.fetch!(opts, :areas)
    content = Keyword.get(opts, :content, %{})
    delegations = Keyword.get(opts, :delegations, [])
    network = create_network(unique("noleak"), Enum.map(areas, &delegated(area(&1), delegations)))
    seed_roles(network, ["role:director"])
    boss = member_permissions(true) ++ @networks
    asker = member_permissions() ++ @networks

    tokens = %{
      "boss" => member(network, "boss", :person, ["role:boss", "role:director"], boss, true),
      "asker" => member(network, "asker", :agent, [], asker, false)
    }

    w = %{network: network, port: port, tokens: tokens, ids: %{}}

    # `pub`, which the asker reads, goes first: what is hidden is newer, so it would head a page it leaked
    # into
    w =
      content
      |> Enum.sort_by(fn {zone, _} -> {zone != :pub, zone} end)
      |> Enum.reduce(w, fn {zone, what}, w ->
        if @zones[zone].area in areas, do: fill(w, zone, what), else: w
      end)

    w = hold(w, Keyword.get(opts, :held, []))
    w = hang_on_public_case(w, Map.keys(content))
    w = make_wait(w, Keyword.get(opts, :waits))

    for zone <- Keyword.get(opts, :asked, []), _ <- 1..2 do
      ok(as(w, "boss", "search", %{"question" => question(zone)}))
    end

    for {from, to} <- Keyword.get(opts, :links, []),
        a = w.ids["#{from}_claim"],
        b = w.ids["#{to}_claim"] do
      ok(
        as(w, "boss", "link", %{
          "requestId" => rid(),
          "from" => a,
          "to" => b,
          "type" => "depends_on"
        })
      )
    end

    for {area, level} <- Keyword.get(opts, :visibility, %{}), area in areas do
      ok(
        as(w, "boss", "manage_areas", %{
          "action" => "update",
          "areaId" => area,
          "visibility" => level
        })
      )
    end

    w
  end

  defp hold(w, zones) do
    for zone <- zones, %{area: area, word: word} = @zones[zone] do
      %{"workId" => id} =
        ok(
          as(w, "boss", "work", %{
            "action" => "create",
            "requestId" => rid(),
            "area" => area,
            "title" => "Order paper for the #{word} Ledger"
          })
        )

      start = %{"action" => "update", "id" => id, "state" => "in_progress"}
      ok(as(w, "boss", "work", Map.put(start, "requestId", rid())))
    end

    w
  end

  # a work `asker` reads and has to do, waiting for works of areas it may not see
  defp make_wait(w, nil), do: w

  defp make_wait(w, zones) do
    %{"workId" => id} =
      ok(
        as(w, "boss", "work", %{
          "action" => "create",
          "requestId" => rid(),
          "area" => "publica",
          "title" => "Publish the #{word(:pub)} page",
          "assignees" => ["asker"]
        })
      )

    if zones != [] do
      ok(
        as(w, "boss", "work", %{
          "action" => "update",
          "requestId" => rid(),
          "id" => id,
          "addDependsOn" => Enum.map(zones, &w.ids["#{&1}_work"])
        })
      )
    end

    put(w, :pub, "wait", id)
  end

  # what `calls/1` names of a zone and may hang from a case (ADR-132)
  @hangable [
    {"claim", "claim"},
    {"document", "doc"},
    {"pointer", "pointer"},
    {"work", "work"},
    {"gap", "gap"},
    {"entity", "entity"}
  ]

  # The owner hangs from the public case, which `asker` reads, one thing of each kind of every zone that holds
  # something: what `asker` does not see of it has to change nothing.
  defp hang_on_public_case(%{ids: %{"pub_case" => public}} = w, zones) do
    for zone <- Enum.sort(zones), {type, key} <- @hangable, id = w.ids["#{zone}_#{key}"] do
      ok(
        as(w, "boss", "workflow", %{
          "action" => "case-attach",
          "requestId" => rid(),
          "id" => public,
          "target" => %{"type" => type, "id" => id}
        })
      )
    end

    w
  end

  defp hang_on_public_case(w, _zones), do: w

  # The evidence of the claim is a fragment with its page (SPRINT-084). No import runs in the battery,
  # so it is written to the store as an import would.
  defp evidence(w, area, document_id, claim, text) do
    {:ok, config, _} = TejenteWeb.Composition.load_config(w.network)
    d = TejenteWeb.Composition.deps(w.network, config)

    fragment =
      Tejente.Knowledge.Documents.Domain.Fragment.build(
        %{id: document_id, area: area},
        1,
        "sha",
        0,
        text,
        7
      )

    d.uow.in_area(d.scope, area, fn tx ->
      :ok = d.fragments.save_all(tx, [fragment])
      :ok = d.fragments.link(tx, claim, fragment.id, text)
    end)
  end

  defp delegated(%{"id" => "publica"} = spec, [_ | _] = delegations),
    do: put_in(spec, ["policy", "delegations"], delegations)

  defp delegated(spec, _delegations), do: spec

  defp area("publica"), do: spec("publica", "public")
  defp area("comercial"), do: spec("comercial", "internal", "Clients and offers.")
  defp area("finanzas"), do: spec("finanzas", "role:boss", "Money of the company.")
  defp area("direccion"), do: Map.put(spec("direccion", "role:director"), "parent", "comercial")
  defp area("nominas"), do: Map.put(spec("nominas", "internal"), "parent", "comercial")
  defp area("ofertas"), do: Map.put(spec("ofertas", "internal"), "parent", "comercial")

  defp spec(id, visibility, description \\ nil) do
    base = %{
      "id" => id,
      "owner" => "role:boss",
      "policy" => %{"level" => "open", "defaultVisibility" => visibility}
    }

    if description, do: Map.put(base, "description", description), else: base
  end

  def as(w, who, "events/poll" = method, args) do
    %{message: message} =
      rpc(w.port, Map.fetch!(w.tokens, who), w.network, method, args, %{
        "mcp-name" => args["name"]
      })

    case message do
      # a cursor is a position in the store of the whole network, so it differs between two worlds
      %{"result" => %{"events" => events} = result} ->
        events = Enum.map(events, &Map.delete(&1, "cursor"))
        %{error?: false, body: %{result | "events" => events} |> Map.delete("cursor")}

      %{"error" => error} ->
        %{error?: true, body: error}
    end
  end

  def as(w, who, tool, args),
    do: call(w.port, Map.fetch!(w.tokens, who), w.network, tool, args)

  def ok(result) do
    assert %{error?: false, body: body} = result
    body
  end

  defp rid, do: unique("req")

  defp put(w, zone, key, id), do: put_in(w.ids["#{zone}_#{key}"], id)

  @doc "Publishes a claim as the owner."
  def publish(w, area, text, extra \\ %{}) do
    args =
      Map.merge(
        %{
          "requestId" => rid(),
          "type" => "new",
          "area" => area,
          "text" => text,
          "source" => %{"location" => "drive://#{area}", "excerpt" => text}
        },
        extra
      )

    ok(as(w, "boss", "propose", args))["claimId"]
  end

  defp fill(w, zone, :claim) do
    extra = if zone == :res, do: %{"visibility" => "role:director"}, else: %{}
    put(w, zone, "claim", publish(w, @zones[zone].area, claim_text(zone), extra))
  end

  defp fill(w, zone, :full) do
    %{area: area, word: word} = @zones[zone]
    w = fill(w, zone, :claim)
    claim = w.ids["#{zone}_claim"]
    boss = fn tool, args -> ok(as(w, "boss", tool, args)) end

    boss.("entity", %{
      "action" => "types",
      "op" => "declare",
      "requestId" => rid(),
      "area" => area,
      "name" => "#{word}type",
      "kind" => "generic"
    })

    entity =
      boss.("entity", %{
        "action" => "create",
        "requestId" => rid(),
        "area" => area,
        "type" => "#{word}type",
        "name" => "#{word} Ledger",
        "externalId" => "#{word}-7",
        # WN3: somebody answers for it, so that who_knows has a person it could tell of a hidden area
        "responsible" => "boss"
      })

    entity_id = entity["entityId"]

    boss.("entity", %{
      "action" => "link",
      "requestId" => rid(),
      "id" => entity_id,
      "target" => claim
    })

    pointer =
      boss.("pointer", %{
        "action" => "create",
        "requestId" => rid(),
        "area" => area,
        "name" => "#{word} balance",
        "description" => "Where the #{word} balance lives.",
        "destination" => entity_id,
        "procedure" => "Open the #{word} sheet and read the total."
      })

    pointer_id = pointer["pointerId"]
    boss.("decide", %{"requestId" => rid(), "ids" => [pointer_id], "action" => "approve"})

    boss.("pointer", %{
      "action" => "link",
      "requestId" => rid(),
      "id" => pointer_id,
      "target" => claim,
      "useNote" => "Check the #{word} balance."
    })

    work =
      boss.("work", %{
        "action" => "create",
        "requestId" => rid(),
        "area" => area,
        "title" => "Review the #{word} settlement",
        "links" => [%{"type" => "claim", "id" => claim}]
      })

    work_id = work["workId"]

    note =
      boss.("work", %{
        "action" => "note",
        "requestId" => rid(),
        "id" => work_id,
        "note" => "#{word} settlement half checked."
      })

    gap =
      boss.("report_gap", %{
        "requestId" => rid(),
        "question" => gap_question(zone),
        "suggestedArea" => area
      })

    doc =
      boss.("custody", %{
        "action" => "deposit",
        "requestId" => rid(),
        "area" => area,
        "title" => "#{word} minutes",
        "name" => "minutes.md",
        "text" => "#{word} wholesale settlement #{zone} minutes of the meeting."
      })

    evidence(w, area, doc["documentId"], claim, "#{word} settlement #{zone} page of the minutes.")

    link =
      boss.("custody", %{
        "action" => "deposit",
        "requestId" => rid(),
        "area" => area,
        "title" => "#{word} board",
        "description" => "#{word} tracker for #{zone}",
        "url" => "https://example.com/#{String.downcase(word)}/#{zone}"
      })

    skill =
      boss.("skill", %{
        "action" => "publish",
        "requestId" => rid(),
        "area" => area,
        "name" => "#{String.downcase(word)}-close",
        "version" => "1.0.0",
        "text" => "---\nname: #{String.downcase(word)}-close\ndescription: #{word}\n---\nSteps.",
        "confirm" => true
      })

    boss.("decide", %{"requestId" => rid(), "ids" => [skill["versionId"]], "action" => "approve"})

    # a second version, taken back: what `diff` says of a retired one (SK39)
    second =
      boss.("skill", %{
        "action" => "publish",
        "requestId" => rid(),
        "area" => area,
        "name" => "#{String.downcase(word)}-close",
        "version" => "1.1.0",
        "text" =>
          "---\nname: #{String.downcase(word)}-close\ndescription: #{word}\n---\n#{word} step.",
        "confirm" => true
      })

    boss.("decide", %{"requestId" => rid(), "ids" => [second["versionId"]], "action" => "approve"})

    boss.("skill", %{
      "action" => "retire",
      "requestId" => rid(),
      "area" => area,
      "name" => "#{String.downcase(word)}-close",
      "version" => "1.1.0",
      "reason" => "#{word} was wrong."
    })

    # and the one offered now, so that `diff` compares two approved versions with their lines
    third =
      boss.("skill", %{
        "action" => "publish",
        "requestId" => rid(),
        "area" => area,
        "name" => "#{String.downcase(word)}-close",
        "version" => "1.2.0",
        "text" =>
          "---\nname: #{String.downcase(word)}-close\ndescription: #{word}\n---\n#{word} steps.",
        "confirm" => true
      })

    boss.("decide", %{"requestId" => rid(), "ids" => [third["versionId"]], "action" => "approve"})

    handoff =
      boss.("handoff", %{
        "action" => "send",
        "requestId" => rid(),
        "to" => "boss",
        "text" => "Look at #{word}.",
        "claimId" => claim
      })

    subscription =
      boss.("subscribe", %{"requestId" => rid(), "target" => %{"area" => area}})

    workflow =
      boss.("workflow", %{
        "action" => "create",
        "requestId" => rid(),
        "area" => area,
        "name" => "#{word} proposals",
        "phases" => [
          %{
            "name" => "#{word} draft",
            "responsible" => %{"person" => "boss"},
            "closes" => "The #{word} draft.",
            "workTitle" => "Draft the #{word} offer"
          }
        ]
      })

    boss.("decide", %{
      "requestId" => rid(),
      "ids" => [workflow["versionId"]],
      "action" => "approve"
    })

    # ADR-125: `boss` follows it; `asker` must never see that subscription
    follow =
      boss.("workflow", %{
        "action" => "subscribe",
        "requestId" => rid(),
        "id" => workflow["workflowId"],
        "events" => [%{"event" => "case.started"}]
      })

    a_case =
      boss.("workflow", %{
        "action" => "case-start",
        "requestId" => rid(),
        "area" => area,
        "name" => "#{word} client"
      })

    # a stuck case (PN26) only where `asker` must see nothing: its phase work closed without advancing
    if zone in [:fin, :nom] do
      boss.("work", %{
        "action" => "close",
        "requestId" => rid(),
        "id" => a_case["workId"],
        "outcome" => "rejected",
        "reason" => "#{word} declined."
      })
    end

    # a disputed claim would open no door, so only the hidden zones hold a dispute
    w =
      if zone in [:fin, :nom] do
        dispute =
          boss.("dispute", %{
            "requestId" => rid(),
            "id" => claim,
            "type" => "doubtful",
            "reason" => "#{word} figures look old."
          })

        put(w, zone, "dispute", dispute["disputeId"])
      else
        w
      end

    # a secret the owner asks for: whoever is not them lists and cancels nothing of it (ADR-104)
    secret =
      boss.("secret", %{
        "action" => "request",
        "subject" => "#{word} router password",
        "email" => "guest@example.com"
      })

    w
    |> put(zone, "secret", secret["secretId"])
    |> put(zone, "entity", entity_id)
    |> put(zone, "pointer", pointer_id)
    |> put(zone, "work", work_id)
    |> put(zone, "note", note["noteId"])
    |> put(zone, "gap", gap["gapId"])
    |> put(zone, "doc", doc["documentId"])
    |> put(zone, "link", link["documentId"])
    |> put(zone, "skill", skill["skillId"])
    |> put(zone, "skillv", skill["versionId"])
    |> put(zone, "handoff", handoff["handoffId"])
    |> put(zone, "sub", subscription["subscriptionId"])
    |> put(zone, "workflow", workflow["workflowId"])
    |> put(zone, "follow", follow["subscriptionId"])
    |> put(zone, "wfv", workflow["versionId"])
    |> put(zone, "case", a_case["caseId"])
    |> put(zone, "casework", a_case["workId"])
    |> forms(zone)
  end

  # A draft form of the area and, in the zones that have an area of their own, its published one with a
  # submission. The battery asks by id for the draft only: whoever does not see an area may read and send to
  # its published form, which is meant (FM13).
  defp forms(w, :res), do: w

  defp forms(w, zone) do
    %{area: area, word: word} = @zones[zone]
    boss = &ok(as(w, "boss", "form", Map.put(&1, "requestId", rid())))
    fields = [%{"key" => "note", "label" => "#{word} note", "type" => "short_text"}]

    create =
      &boss.(%{"action" => "create", "area" => area, "name" => &1, "fields" => fields})["formId"]

    draft = create.("#{word} draft form")
    published = create.("#{word} form")

    # its submissions open a case of the workflow of the area, with the data beside its works
    destination = %{"workflowId" => w.ids["#{zone}_workflow"], "highlights" => ["note"]}
    boss.(%{"action" => "update", "id" => published, "destination" => destination})
    boss.(%{"action" => "publish", "id" => published})

    sent =
      boss.(%{"action" => "submit", "id" => published, "data" => %{"note" => "#{word} sent"}})

    %{"caseId" => case_id} =
      ok(as(w, "boss", "form", %{"action" => "submission-get", "id" => sent["submissionId"]}))

    %{"steps" => [%{"workId" => work_id} | _]} =
      ok(as(w, "boss", "workflow", %{"action" => "case-get", "id" => case_id}))

    # an open link of the published one (FM59): its name is of the area, and its address never told again
    link =
      boss.(%{"action" => "link-create", "id" => published, "name" => "#{word} link"})

    w
    |> put(zone, "flink", link["linkId"])
    |> put(zone, "form", draft)
    |> put(zone, "formpub", published)
    |> put(zone, "fsub", sent["submissionId"])
    |> put(zone, "fcase", case_id)
    |> put(zone, "fwork", work_id)
  end

  # --- what an actor without access calls ---------------------------------------

  @prefixes %{
    "claim" => "claim",
    "entity" => "entity",
    "pointer" => "pointer",
    "work" => "work",
    "note" => "note",
    "gap" => "gap",
    "doc" => "document",
    "link" => "document",
    "skill" => "skill",
    "skillv" => "skillv",
    "handoff" => "handoff",
    "sub" => "subscription",
    "dispute" => "dispute",
    "workflow" => "workflow",
    "wfv" => "wfv",
    "case" => "case",
    "casework" => "work",
    "follow" => "wfsub",
    "form" => "form",
    "formpub" => "form",
    "flink" => "formlink",
    "fsub" => "submission",
    "fcase" => "case",
    "fwork" => "work",
    "secret" => "secretreq"
  }

  @doc """
  Every id the calls name. A world that does not hold one gets a made up one of the same shape, the same for
  the whole world: what is hidden and what never existed are asked for with the same call.
  """
  def refs(w) do
    for zone <- Map.keys(@zones), {key, prefix} <- @prefixes, into: %{} do
      name = "#{zone}_#{key}"
      {name, Map.get(w.ids, name) || "#{prefix}_#{Ecto.UUID.generate()}"}
    end
  end

  @doc "The calls, in order: `{label, tool, args}`. Reads first, then what writes."
  def calls(r) do
    reads(r) ++ writes(r)
  end

  defp reads(r) do
    hidden = [:fin, :nom, :com, :dir, :res]

    fixed = [
      {"whoami", "whoami", %{}},
      {"help", "help", %{}},
      {"onboarding guide", "onboarding", %{"action" => "guide"}},
      {"onboarding decline", "onboarding", %{"action" => "decline"}},
      {"whoami after", "whoami", %{}},
      {"listen install", "listen", %{"action" => "install"}},
      {"list_areas", "list_areas", %{"depth" => 10, "includePolicy" => true}},
      {"explore answerable", "explore", %{"mode" => "answerable", "limit" => 20}},
      {"explore popular", "explore", %{"mode" => "popular", "limit" => 20}},
      {"explore likely_gaps", "explore", %{"mode" => "likely_gaps", "limit" => 20}},
      {"explore for_me", "explore", %{"mode" => "for_me", "context" => "finance", "limit" => 20}},
      {"explore to_review", "explore", %{"mode" => "to_review"}},
      {"search publica", "search", %{"question" => question(:pub)}},
      {"search publica+", "search",
       %{"question" => "wholesale settlement terms closes monthly?", "includeHistorical" => true}},
      {"search unrelated", "search", %{"question" => "Zeppelins fly above bakery."}},
      {"list_claims", "list_claims", %{"limit" => 50}},
      {"neighbours far", "neighbours", %{"id" => r["far_claim"]}},
      {"trace far", "trace", %{"id" => r["far_claim"], "direction" => "both", "depth" => 10}},
      {"trace publica deep", "trace",
       %{"id" => r["pub_claim"], "direction" => "both", "depth" => 10}},
      {"paths publica far", "paths", %{"from" => r["pub_claim"], "to" => r["far_claim"]}},
      {"list_claims keywords", "list_claims", %{"keywords" => ["settlement"]}},
      {"neighbours publica", "neighbours", %{"id" => r["pub_claim"]}},
      {"trace publica", "trace", %{"id" => r["pub_claim"], "direction" => "both"}},
      {"history publica", "history", %{"area" => "publica"}},
      {"catch_up", "catch_up", %{}},
      {"catch_up publica", "catch_up", %{"area" => "publica"}},
      {"catch_up page", "catch_up", %{"area" => "publica", "limit" => 1}},
      {"custody list", "custody", %{"action" => "list"}},
      {"form list", "form", %{"action" => "list"}},
      {"form list archived", "form", %{"action" => "list", "archived" => true}},
      {"work search", "work", %{"action" => "search"}},
      {"work search waiting", "work", %{"action" => "search", "waiting" => true}},
      {"work search not waiting", "work", %{"action" => "search", "waiting" => false}},
      {"work get waiting", "work", %{"action" => "get", "id" => r["pub_wait"]}},
      {"work get public", "work", %{"action" => "get", "id" => r["pub_work"]}},
      {"pending", "pending", %{}},
      {"events work publica", "events/poll",
       %{"name" => "knowledge.work", "arguments" => %{"area" => "publica"}, "cursor" => "0"}},
      {"entity search", "entity", %{"action" => "search"}},
      {"entity search text", "entity", %{"action" => "search", "text" => "Ledger"}},
      {"entity types", "entity", %{"action" => "types", "op" => "list"}},
      {"pointer search", "pointer", %{"action" => "search"}},
      {"workflow list", "workflow", %{"action" => "list"}},
      {"workflow list archived", "workflow", %{"action" => "list", "archived" => true}},
      {"handoff inbox", "handoff", %{"action" => "inbox"}},
      # their totals count only what the actor sees, whatever the page (PG6)
      {"handoff inbox page", "handoff", %{"action" => "inbox", "limit" => 1}},
      {"custody list page", "custody", %{"action" => "list", "limit" => 1}},
      {"custody list keywords", "custody", %{"action" => "list", "keywords" => ["minutes"]}},
      {"list_imports page", "list_imports", %{"limit" => 1}},
      {"skill list", "skill", %{"action" => "list"}},
      {"skill setup", "skill", %{"action" => "setup"}},
      {"list_subscriptions", "list_subscriptions", %{}},
      {"list_imports", "list_imports", %{}},
      {"member list", "member", %{"action" => "list"}},
      {"member get boss", "member", %{"action" => "get", "actorId" => "boss"}},
      {"member get asker", "member", %{"action" => "get", "actorId" => "asker"}},
      {"member create", "member",
       %{
         "action" => "create",
         "email" => "new@example.com",
         "actorId" => "nueva",
         "requestId" => rid()
       }},
      {"member reset_password", "member",
       %{"action" => "reset_password", "actorId" => "boss", "confirm" => "boss"}},
      {"admin_log list", "admin_log", %{"action" => "list"}},
      {"agent_key list", "agent_key", %{"action" => "list"}},
      {"agent_key revoke", "agent_key",
       %{"action" => "revoke", "id" => "a", "kind" => "key", "confirm" => "a"}},
      {"manage_areas list", "manage_areas", %{"action" => "list"}},
      {"role list", "role", %{"action" => "list"}},
      {"role get", "role", %{"action" => "get", "id" => "role:boss"}},
      {"role effective", "role", %{"action" => "effective"}},
      {"role preview", "role",
       %{"action" => "preview", "change" => "archive_role", "id" => "role:boss"}},
      {"access list", "access", %{"action" => "list"}},
      {"pending", "pending", %{}},
      {"pending summary", "pending", %{"summary" => true}},
      {"pending new types", "pending", %{"types" => ["skill_update", "access", "pointer"]}},
      {"pending workflow", "pending", %{"types" => ["workflow"]}},
      {"pending case", "pending", %{"types" => ["case"]}},
      {"list_areas diagram", "list_areas", %{"action" => "diagram", "depth" => 10}},
      {"pending diagram", "pending", %{"action" => "diagram"}},
      {"secret list", "secret", %{"action" => "list"}},
      {"who_knows publica", "who_knows", %{"question" => question(:pub)}},
      {"who_knows topic", "who_knows", %{"question" => "wholesale settlement terms"}},
      {"who_knows unrelated", "who_knows", %{"question" => "Zeppelins fly above bakery?"}},
      follow("events workflow publica", %{"area" => "publica"}),
      follow("events workflow case publica", %{"case" => r["pub_case"]})
    ]

    per_zone =
      for zone <- hidden, call <- zone_reads(r, zone), do: call

    fixed ++ per_zone
  end

  # the MCP event `knowledge.workflow` (MC37), read from the start of the network
  defp follow(label, args),
    do:
      {label, "events/poll",
       %{"name" => "knowledge.workflow", "arguments" => args, "cursor" => "0"}}

  defp zone_reads(r, zone) do
    %{area: area, word: word} = @zones[zone]
    id = &r["#{zone}_#{&1}"]
    skill = "#{String.downcase(word)}-close"

    [
      {"list_areas root #{area}", "list_areas", %{"root" => area}},
      # whole, not cut at five: which of two questions asked as often goes first depends on the
      # millisecond each was asked, and every call of the battery moves its clock
      {"explore areas #{area}", "explore",
       %{"mode" => "popular", "areas" => [area], "limit" => 20}},
      {"search #{area}", "search", %{"question" => question(zone)}},
      {"search entity #{area}", "search", %{"question" => "Tell me about #{word} Ledger"}},
      {"search in #{area}", "search", %{"question" => question(zone), "areas" => [area]}},
      {"search gap #{area}", "search", %{"question" => gap_question(zone)}},
      {"who_knows #{area}", "who_knows", %{"question" => question(zone)}},
      {"who_knows in #{area}", "who_knows", %{"question" => question(zone), "areas" => [area]}},
      {"who_knows gap #{area}", "who_knows", %{"question" => gap_question(zone)}},
      {"who_knows entity #{area}", "who_knows",
       %{"question" => "Who answers for #{word} Ledger?"}},
      {"list_claims area #{area}", "list_claims", %{"area" => area}},
      {"list_claims cursor #{area}", "list_claims", %{"cursor" => id.("claim")}},
      {"get_claim #{area}", "get_claim", %{"id" => id.("claim"), "includeEvidence" => true}},
      {"neighbours #{area}", "neighbours", %{"id" => id.("claim")}},
      {"paths #{area}", "paths", %{"from" => r["pub_claim"], "to" => id.("claim")}},
      {"trace #{area}", "trace", %{"id" => id.("claim"), "direction" => "both"}},
      {"history claim #{area}", "history", %{"id" => id.("claim")}},
      {"history gap #{area}", "history", %{"id" => id.("gap")}},
      {"history handoff #{area}", "history", %{"id" => id.("handoff")}},
      {"history area #{area}", "history", %{"area" => area}},
      {"catch_up area #{area}", "catch_up", %{"area" => area}},
      {"custody list #{area}", "custody", %{"action" => "list", "area" => area}},
      {"custody list words #{area}", "custody", %{"action" => "list", "keywords" => [word]}},
      {"custody get #{area}", "custody", %{"action" => "get", "documentId" => id.("doc")}},
      {"custody get link #{area}", "custody", %{"action" => "get", "documentId" => id.("link")}},
      {"work search #{area}", "work", %{"action" => "search", "areas" => [area]}},
      {"work search area #{area}", "work", %{"action" => "search", "area" => area}},
      {"work get #{area}", "work", %{"action" => "get", "id" => id.("work")}},
      {"work get notes #{area}", "work", %{"action" => "get", "id" => id.("work"), "limit" => 1}},
      {"entity get #{area}", "entity", %{"action" => "get", "id" => id.("entity")}},
      {"entity alias #{area}", "entity", %{"action" => "search", "alias" => "#{word}-7"}},
      {"entity search works #{area}", "entity",
       %{"action" => "search", "text" => "#{word} Ledger"}},
      {"entity types #{area}", "entity", %{"action" => "types", "op" => "list", "area" => area}},
      {"pointer get #{area}", "pointer", %{"action" => "get", "id" => id.("pointer")}},
      {"pointer search #{area}", "pointer", %{"action" => "search", "areas" => [area]}},
      follow("events workflow #{area}", %{"area" => area}),
      follow("events workflow case #{area}", %{"case" => id.("case")}),
      {"workflow get #{area}", "workflow", %{"action" => "get", "id" => id.("workflow")}},
      {"workflow get area #{area}", "workflow", %{"action" => "get", "area" => area}},
      {"workflow list #{area}", "workflow", %{"action" => "list", "area" => area}},
      {"workflow systems #{area}", "workflow", %{"action" => "systems", "area" => area}},
      {"workflow case-get #{area}", "workflow", %{"action" => "case-get", "id" => id.("case")}},
      {"workflow diagram #{area}", "workflow", %{"action" => "diagram", "id" => id.("workflow")}},
      {"workflow diagram area #{area}", "workflow", %{"action" => "diagram", "area" => area}},
      {"workflow case-diagram #{area}", "workflow",
       %{"action" => "case-diagram", "id" => id.("case")}},
      {"workflow case-search #{area}", "workflow", %{"action" => "case-search", "area" => area}},
      {"workflow case-search of #{area}", "workflow",
       %{"action" => "case-search", "id" => id.("workflow")}},
      {"workflow status #{area}", "workflow", %{"action" => "status", "area" => area}},
      {"workflow phase-times #{area}", "workflow",
       %{"action" => "phase-times", "id" => id.("workflow")}},
      {"workflow phase-times area #{area}", "workflow",
       %{"action" => "phase-times", "area" => area}},
      {"workflow phase-times version #{area}", "workflow",
       %{"action" => "phase-times", "id" => id.("workflow"), "version" => 1}},
      {"workflow subscriptions #{area}", "workflow", %{"action" => "subscriptions"}},
      {"workflow subscription #{area}", "workflow",
       %{"action" => "subscription", "id" => id.("follow")}},
      {"form list #{area}", "form", %{"action" => "list", "area" => area}},
      {"form get #{area}", "form", %{"action" => "get", "id" => id.("form")}},
      {"form submissions #{area}", "form", %{"action" => "submissions", "id" => id.("formpub")}},
      {"form submissions draft #{area}", "form",
       %{"action" => "submissions", "id" => id.("form")}},
      {"form submissions of a link #{area}", "form",
       %{"action" => "submissions", "id" => id.("formpub"), "link" => id.("flink")}},
      {"form submission-get #{area}", "form",
       %{"action" => "submission-get", "id" => id.("fsub")}},
      {"work get phase #{area}", "work", %{"action" => "get", "id" => id.("casework")}},
      {"work get of a form #{area}", "work", %{"action" => "get", "id" => id.("fwork")}},
      {"workflow case-get of a form #{area}", "workflow",
       %{"action" => "case-get", "id" => id.("fcase")}},
      {"skill list #{area}", "skill", %{"action" => "list", "area" => area}},
      {"skill get #{area}", "skill", %{"action" => "get", "area" => area, "name" => skill}},
      {"skill install #{area}", "skill",
       %{"action" => "install", "area" => area, "name" => skill}},
      {"skill diff #{area}", "skill",
       %{"action" => "diff", "area" => area, "name" => skill, "from" => "1.0.0"}},
      {"skill diff retired #{area}", "skill",
       %{"action" => "diff", "id" => id.("skill"), "from" => "1.1.0", "to" => "1.0.0"}},
      {"access list #{area}", "access", %{"action" => "list", "area" => area}},
      {"access get #{area}", "access",
       %{"action" => "get", "id" => "areq_" <> Ecto.UUID.generate()}},
      {"role effective #{area}", "role", %{"action" => "effective", "area" => area}},
      {"pending area #{area}", "pending", %{"area" => area}},
      {"list_areas diagram root #{area}", "list_areas", %{"action" => "diagram", "root" => area}},
      {"pending diagram area #{area}", "pending", %{"action" => "diagram", "area" => area}},
      {"pending diagram phase #{area}", "pending",
       %{"action" => "diagram", "phase" => "#{word} draft"}},
      {"pending phase #{area}", "pending", %{"phase" => "#{word} draft"}},
      {"pending summary phase #{area}", "pending",
       %{"phase" => "#{word} draft", "summary" => true}},
      {"work search phase #{area}", "work", %{"action" => "search", "phase" => "#{word} draft"}}
    ]
  end

  defp writes(r) do
    w = &Map.merge(%{"requestId" => rid()}, &1)

    general = [
      {"secret request", "secret",
       %{"action" => "request", "subject" => "Harbour code", "email" => "guest@example.com"}},
      {"decide batch hidden", "decide",
       w.(%{
         "ids" => [r["fin_skillv"], r["fin_pointer"], r["fin_dispute"], r["nom_claim"]],
         "action" => "approve"
       })},
      {"skill setup declined", "skill", %{"action" => "setup", "declined" => true}},
      {"skill setup-update", "skill",
       w.(%{"action" => "setup-update", "houseRules" => "Ask first.", "confirm" => true})},
      {"report_gap plain", "report_gap", w.(%{"question" => "Which tide opens the harbour?"})},
      {"report_gap may know", "report_gap",
       w.(%{"question" => "Which tide opens the old gate?", "mayKnow" => ["boss"]})},
      {"report_gap may know nobody", "report_gap",
       w.(%{"question" => "Which tide opens the new gate?", "mayKnow" => ["nobody"]})},
      {"link external", "link",
       w.(%{
         "from" => "#{word(:fin)}type:#{word(:fin)}-7",
         "to" => r["pub_claim"],
         "type" => "uses"
       })},
      {"subscribe query", "subscribe",
       w.(%{"target" => %{"query" => "wholesale settlement closes"}})},
      {"propose publica", "propose",
       w.(%{
         "type" => "new",
         "area" => "publica",
         "text" => "#{word(:pub)} opens at nine.",
         "source" => %{"location" => "drive://x"}
       })}
    ]

    per_zone = for zone <- [:fin, :nom, :com, :dir, :res], call <- zone_writes(r, zone), do: call

    general ++ per_zone ++ waiting_writes(r)
  end

  # about the work of `publica` that waits: starting it, and taking off what `asker` does not see
  defp waiting_writes(r) do
    update = &Map.merge(%{"requestId" => rid(), "action" => "update", "id" => r["pub_wait"]}, &1)

    [
      {"work take waiting", "work", update.(%{"state" => "in_progress"})},
      {"work waiting add missing", "work", update.(%{"addDependsOn" => ["work_nowhere"]})},
      {"work waiting remove hidden", "work",
       update.(%{"removeDependsOn" => [r["fin_work"], r["nom_work"]]})},
      {"work waiting add hidden", "work", update.(%{"addDependsOn" => [r["fin_work"]]})},
      {"work waiting get after", "work", %{"action" => "get", "id" => r["pub_wait"]}},
      {"work waiting start anyway", "work",
       update.(%{"state" => "in_progress", "startAnyway" => true})}
    ]
  end

  # case-attach and case-detach of each kind of thing of the zone, on the public case and on its own (NL: hidden
  # and missing alike, also when the hidden one does hang)
  defp hang_writes(r, zone) do
    %{area: area} = @zones[zone]

    for {type, key} <- @hangable,
        {action, on, case_id} <- [
          {"case-attach", "public", r["pub_case"]},
          {"case-detach", "public", r["pub_case"]},
          {"case-detach", "its", r["#{zone}_case"]}
        ] do
      {"workflow #{action} #{type} of #{area} on #{on} case", "workflow",
       %{
         "requestId" => rid(),
         "action" => action,
         "id" => case_id,
         "target" => %{"type" => type, "id" => r["#{zone}_#{key}"]}
       }}
    end
  end

  defp zone_writes(r, zone) do
    %{area: area, word: word} = @zones[zone]
    id = &r["#{zone}_#{&1}"]
    w = &Map.merge(%{"requestId" => rid()}, &1)
    source = %{"location" => "drive://x"}
    new = %{"type" => "new", "source" => source}

    hang_writes(r, zone) ++
      [
        {"secret cancel #{area}", "secret", %{"action" => "cancel", "secretId" => id.("secret")}},
        {"report_gap same as claim #{area}", "report_gap", w.(%{"question" => question(zone)})},
        {"report_gap may know #{area}", "report_gap",
         w.(%{"question" => "Which tide closes #{word}?", "mayKnow" => ["boss"]})},
        {"report_gap same as gap #{area}", "report_gap", w.(%{"question" => gap_question(zone)})},
        {"report_gap suggested #{area}", "report_gap",
         w.(%{"question" => "Which tide opens #{word}?", "suggestedArea" => area})},
        {"expect_questions #{area}", "expect_questions",
         w.(%{"area" => area, "questions" => ["When does #{word} open?"]})},
        {"expect_questions publica #{area}", "expect_questions",
         w.(%{"area" => "publica", "questions" => [question(zone)]})},
        {"propose into #{area}", "propose",
         w.(Map.merge(new, %{"area" => area, "text" => "x y z"}))},
        {"propose duplicate #{area}", "propose",
         w.(Map.merge(new, %{"area" => "publica", "text" => claim_text(zone), "dryRun" => true}))},
        {"propose about #{area}", "propose",
         w.(%{
           "type" => "change",
           "area" => "publica",
           "about" => id.("claim"),
           "text" => "Changed.",
           "source" => source
         })},
        {"propose resolvesGap #{area}", "propose",
         w.(
           Map.merge(new, %{
             "area" => "publica",
             "text" => "An answer.",
             "resolvesGap" => id.("gap")
           })
         )},
        {"ingest into #{area}", "ingest",
         w.(%{
           "area" => area,
           "mode" => "pre_extracted",
           "source" => %{"location" => "drive://y", "file" => file()},
           "claims" => []
         })},
        {"ingest linkTo #{area}", "ingest",
         w.(%{
           "area" => "publica",
           "linkTo" => id.("claim"),
           "source" => %{"location" => "drive://y"}
         })},
        {"ingest document #{area}", "ingest",
         w.(%{"area" => "publica", "documentId" => id.("doc")})},
        {"link from publica #{area}", "link",
         w.(%{"from" => r["pub_claim"], "to" => id.("claim"), "type" => "uses"})},
        {"link from #{area}", "link",
         w.(%{"from" => id.("claim"), "to" => r["pub_claim"], "type" => "uses"})},
        {"dispute #{area}", "dispute",
         w.(%{"id" => id.("claim"), "type" => "doubtful", "reason" => "Unsure."})},
        {"dispute against #{area}", "dispute",
         w.(%{
           "id" => r["pub_claim"],
           "type" => "contradiction",
           "against" => id.("claim"),
           "reason" => "Unsure."
         })},
        {"move_claim from #{area}", "move_claim",
         w.(%{"id" => id.("claim"), "area" => "publica", "reason" => "Wrong area."})},
        {"move_claim into #{area}", "move_claim",
         w.(%{"id" => r["pub_claim"], "area" => area, "reason" => "Wrong area."})},
        {"decide claim #{area}", "decide", w.(%{"ids" => [id.("claim")], "action" => "renew"})},
        {"decide dryRun claim #{area}", "decide",
         w.(%{"ids" => [id.("claim")], "action" => "archive", "dryRun" => true})},
        {"decide dryRun gap #{area}", "decide",
         w.(%{
           "ids" => [id.("gap")],
           "action" => "close_gap",
           "closeReason" => "not_applicable",
           "dryRun" => true
         })},
        {"decide dryRun dispute #{area}", "decide",
         w.(%{"ids" => [id.("dispute")], "action" => "approve", "dryRun" => true})},
        {"decide dryRun skill #{area}", "decide",
         w.(%{"ids" => [id.("skillv")], "action" => "approve", "dryRun" => true})},
        {"decide merge into claim #{area}", "decide",
         w.(%{"ids" => [r["pub_claim"]], "action" => "merge", "mergeInto" => id.("claim")})},
        {"decide dryRun merge into claim #{area}", "decide",
         w.(%{
           "ids" => [r["pub_claim"]],
           "action" => "merge",
           "mergeInto" => id.("claim"),
           "dryRun" => true
         })},
        {"decide undo claim #{area}", "decide",
         w.(%{"ids" => [id.("claim")], "action" => "undo", "reason" => "Wrong one."})},
        {"decide dryRun undo claim #{area}", "decide",
         w.(%{"ids" => [id.("claim")], "action" => "undo", "dryRun" => true})},
        {"decide undo gap #{area}", "decide",
         w.(%{"ids" => [id.("gap")], "action" => "undo", "reason" => "Wrong one."})},
        {"decide undo dispute #{area}", "decide",
         w.(%{"ids" => [id.("dispute")], "action" => "undo", "reason" => "Wrong one."})},
        {"decide undo skill #{area}", "decide",
         w.(%{"ids" => [id.("skillv")], "action" => "undo", "reason" => "Wrong one."})},
        {"decide gap #{area}", "decide",
         w.(%{"ids" => [id.("gap")], "action" => "close_gap", "closeReason" => "live_data"})},
        {"decide pointer #{area}", "decide",
         w.(%{"ids" => [id.("pointer")], "action" => "approve"})},
        {"decide skill #{area}", "decide",
         w.(%{"ids" => [id.("skillv")], "action" => "approve"})},
        {"decide dispute #{area}", "decide",
         w.(%{"ids" => [id.("dispute")], "action" => "approve"})},
        {"update_gap ids #{area}", "update_gap",
         w.(%{"ids" => [id.("gap")], "action" => "assign", "area" => "publica"})},
        {"update_gap into #{area}", "update_gap",
         w.(%{"ids" => [r["pub_gap"]], "action" => "assign", "area" => area})},
        {"subscribe claim #{area}", "subscribe", w.(%{"target" => %{"claim" => id.("claim")}})},
        {"subscribe area #{area}", "subscribe", w.(%{"target" => %{"area" => area}})},
        {"subscribe query in #{area}", "subscribe",
         w.(%{"target" => %{"query" => "settlement", "areas" => [area]}})},
        {"subscribe cancel #{area}", "subscribe", w.(%{"cancel" => id.("sub")})},
        {"work create in #{area}", "work",
         w.(%{"action" => "create", "area" => area, "title" => "A task"})},
        {"work create link claim #{area}", "work",
         w.(%{
           "action" => "create",
           "area" => "publica",
           "title" => "A task",
           "links" => [%{"type" => "claim", "id" => id.("claim")}]
         })},
        {"work create link gap #{area}", "work",
         w.(%{
           "action" => "create",
           "area" => "publica",
           "title" => "A task",
           "links" => [%{"type" => "gap", "id" => id.("gap")}]
         })},
        {"work create link work #{area}", "work",
         w.(%{
           "action" => "create",
           "area" => "publica",
           "title" => "A task",
           "links" => [%{"type" => "work", "id" => id.("work")}]
         })},
        {"work create link document #{area}", "work",
         w.(%{
           "action" => "create",
           "area" => "publica",
           "title" => "A task",
           "links" => [%{"type" => "document", "id" => id.("doc")}]
         })},
        {"work create for agent #{area}", "work",
         w.(%{
           "action" => "create",
           "area" => area,
           "title" => "A task",
           "assignees" => ["asker"],
           "agent" => "nobody",
           "leaseMinutes" => 30
         })},
        {"work take #{area}", "work",
         w.(%{"action" => "update", "id" => id.("work"), "state" => "in_progress"})},
        {"work update #{area}", "work",
         w.(%{"action" => "update", "id" => id.("work"), "title" => "Renamed"})},
        {"work create dependsOn #{area}", "work",
         w.(%{
           "action" => "create",
           "area" => "publica",
           "title" => "A task",
           "dependsOn" => [id.("work")]
         })},
        {"work add dependsOn #{area}", "work",
         w.(%{"action" => "update", "id" => r["pub_work"], "addDependsOn" => [id.("work")]})},
        {"work remove dependsOn #{area}", "work",
         w.(%{"action" => "update", "id" => r["pub_work"], "removeDependsOn" => [id.("work")]})},
        {"work take anyway #{area}", "work",
         w.(%{
           "action" => "update",
           "id" => id.("work"),
           "state" => "in_progress",
           "startAnyway" => true
         })},
        {"work note #{area}", "work",
         w.(%{"action" => "note", "id" => id.("work"), "note" => "Seen."})},
        {"work note-remove #{area}", "work",
         w.(%{"action" => "note-remove", "id" => id.("work"), "noteId" => id.("note")})},
        {"work close #{area}", "work",
         w.(%{"action" => "close", "id" => id.("work"), "outcome" => "done", "reason" => "Done."})},
        {"entity create in #{area}", "entity",
         w.(%{"action" => "create", "area" => area, "type" => "#{word}type", "name" => "Other"})},
        {"entity create same name #{area}", "entity",
         w.(%{
           "action" => "create",
           "area" => "publica",
           "type" => "#{word}type",
           "name" => "#{word} Ledger"
         })},
        {"entity types declare #{area}", "entity",
         w.(%{
           "action" => "types",
           "op" => "declare",
           "area" => area,
           "name" => "n",
           "kind" => "generic"
         })},
        {"entity update #{area}", "entity",
         w.(%{"action" => "update", "id" => id.("entity"), "name" => "Renamed"})},
        {"entity link #{area}", "entity",
         w.(%{"action" => "link", "id" => id.("entity"), "target" => r["pub_claim"]})},
        {"entity unlink #{area}", "entity",
         w.(%{"action" => "unlink", "id" => id.("entity"), "target" => id.("claim")})},
        {"entity merge #{area}", "entity",
         w.(%{
           "action" => "merge",
           "from" => id.("entity"),
           "into" => r["pub_entity"],
           "reason" => "Same."
         })},
        {"entity delete #{area}", "entity",
         w.(%{"action" => "delete", "id" => id.("entity"), "reason" => "Gone."})},
        {"pointer create in #{area}", "pointer",
         w.(%{
           "action" => "create",
           "area" => area,
           "name" => "n",
           "description" => "d",
           "destination" => id.("entity")
         })},
        {"pointer create destination #{area}", "pointer",
         w.(%{
           "action" => "create",
           "area" => "publica",
           "name" => "n",
           "description" => "d",
           "destination" => id.("entity"),
           "procedure" => "Read it."
         })},
        {"pointer link #{area}", "pointer",
         w.(%{
           "action" => "link",
           "id" => id.("pointer"),
           "target" => r["pub_claim"],
           "useNote" => "n"
         })},
        {"pointer retire #{area}", "pointer",
         w.(%{"action" => "retire", "id" => id.("pointer"), "reason" => "Gone."})},
        {"pointer verify #{area}", "pointer",
         w.(%{"action" => "verify", "id" => id.("pointer"), "outcome" => "ok"})},
        {"pointer revise #{area}", "pointer",
         w.(%{"action" => "revise", "id" => id.("pointer"), "procedure" => "Else."})},
        {"pointer update #{area}", "pointer",
         w.(%{"action" => "update", "id" => id.("pointer"), "name" => "Renamed"})},
        {"workflow create in #{area}", "workflow",
         w.(%{
           "action" => "create",
           "area" => area,
           "name" => "n",
           "phases" => [
             %{
               "name" => "p",
               "responsible" => %{"role" => "role:boss"},
               "closes" => "c",
               "workTitle" => "t"
             }
           ]
         })},
        {"workflow update #{area}", "workflow",
         w.(%{"action" => "update", "id" => id.("workflow"), "name" => "Renamed"})},
        {"workflow update notifies #{area}", "workflow",
         w.(%{
           "action" => "update",
           "id" => id.("workflow"),
           "notifies" => [
             %{"system" => "extsys_none", "events" => [%{"event" => "case.started"}]}
           ]
         })},
        {"workflow archive #{area}", "workflow",
         w.(%{"action" => "archive", "id" => id.("workflow"), "reason" => "Gone."})},
        {"decide workflow #{area}", "decide",
         w.(%{"ids" => [id.("wfv")], "action" => "approve"})},
        {"history workflow #{area}", "history", %{"id" => id.("workflow")}},
        {"history case #{area}", "history", %{"id" => id.("case")}},
        {"workflow subscribe in #{area}", "workflow",
         w.(%{
           "action" => "subscribe",
           "area" => area,
           "events" => [%{"event" => "case.started"}]
         })},
        {"workflow subscribe of #{area}", "workflow",
         w.(%{
           "action" => "subscribe",
           "id" => id.("workflow"),
           "events" => [%{"event" => "case.advanced", "phases" => ["nope"]}]
         })},
        {"workflow subscription replace #{area}", "workflow",
         w.(%{
           "action" => "subscription",
           "id" => id.("follow"),
           "events" => [
             %{"event" => "case.started", "title" => "{{case.name}}", "body" => "{{link}}"}
           ]
         })},
        {"workflow unsubscribe #{area}", "workflow",
         w.(%{"action" => "unsubscribe", "id" => id.("follow")})},
        {"form submit #{area}", "form",
         w.(%{"action" => "submit", "id" => id.("form"), "data" => %{"note" => "n"}})},
        {"form create in #{area}", "form",
         w.(%{
           "action" => "create",
           "area" => area,
           "name" => "n",
           "fields" => [%{"key" => "a", "label" => "a", "type" => "date"}]
         })},
        {"form create copy #{area}", "form",
         w.(%{"action" => "create", "area" => "publica", "copyOf" => id.("formpub")})},
        {"form update #{area}", "form",
         w.(%{"action" => "update", "id" => id.("formpub"), "name" => "n"})},
        {"form publish #{area}", "form", w.(%{"action" => "publish", "id" => id.("form")})},
        {"form pause #{area}", "form", w.(%{"action" => "pause", "id" => id.("formpub")})},
        {"form archive #{area}", "form", w.(%{"action" => "archive", "id" => id.("formpub")})},
        {"form submission-process #{area}", "form",
         w.(%{"action" => "submission-process", "id" => id.("fsub")})},
        {"form submission-spam #{area}", "form",
         w.(%{"action" => "submission-spam", "id" => id.("fsub")})},
        {"form create with destination #{area}", "form",
         w.(%{
           "action" => "create",
           "area" => "publica",
           "name" => "n",
           "fields" => [%{"key" => "a", "label" => "a", "type" => "date"}],
           "destination" => %{"workflowId" => id.("workflow")}
         })},
        {"form update destination #{area}", "form",
         w.(%{
           "action" => "update",
           "id" => id.("formpub"),
           "destination" => %{"workflowId" => id.("workflow")}
         })},
        {"form submission-spam ids #{area}", "form",
         w.(%{"action" => "submission-spam", "ids" => [id.("fsub")]})},
        {"form submission-spam ids confirm #{area}", "form",
         w.(%{"action" => "submission-spam", "ids" => [id.("fsub")], "confirm" => true})},
        {"form submission-spam link #{area}", "form",
         w.(%{"action" => "submission-spam", "link" => id.("flink")})},
        {"form link-create #{area}", "form",
         w.(%{"action" => "link-create", "id" => id.("formpub"), "name" => "n"})},
        {"form link-update #{area}", "form",
         w.(%{"action" => "link-update", "id" => id.("flink"), "dailyLimit" => 5})},
        {"form link-revoke #{area}", "form",
         w.(%{"action" => "link-revoke", "id" => id.("flink")})},
        {"form submission-delete #{area}", "form",
         w.(%{"action" => "submission-delete", "id" => id.("fsub")})},
        {"workflow case-start in #{area}", "workflow",
         w.(%{"action" => "case-start", "area" => area, "name" => "n"})},
        {"workflow case-start of #{area}", "workflow",
         w.(%{"action" => "case-start", "id" => id.("workflow"), "name" => "n"})},
        {"workflow case-attach #{area}", "workflow",
         w.(%{
           "action" => "case-attach",
           "id" => id.("case"),
           "target" => %{"type" => "claim", "id" => id.("claim")}
         })},
        {"workflow case-resume #{area}", "workflow",
         w.(%{"action" => "case-resume", "id" => id.("case")})},
        {"workflow case-resend #{area}", "workflow",
         w.(%{"action" => "case-resend", "id" => id.("case")})},
        {"workflow case-upgrade #{area}", "workflow",
         w.(%{"action" => "case-upgrade", "id" => id.("case")})},
        {"workflow case-upgrade phase #{area}", "workflow",
         w.(%{"action" => "case-upgrade", "id" => id.("case"), "phase" => "nope"})},
        {"workflow case-upgrade preview #{area}", "workflow",
         w.(%{"action" => "case-upgrade", "id" => id.("case"), "dryRun" => true})},
        {"workflow case-upgrade all of #{area}", "workflow",
         w.(%{"action" => "case-upgrade", "workflowId" => id.("workflow"), "dryRun" => true})},
        {"workflow case-upgrade every #{area}", "workflow",
         w.(%{"action" => "case-upgrade", "workflowId" => id.("workflow")})},
        {"workflow case-cancel #{area}", "workflow",
         w.(%{"action" => "case-cancel", "id" => id.("case"), "reason" => "Gone."})},
        {"work close phase #{area}", "work",
         w.(%{
           "action" => "close",
           "id" => id.("casework"),
           "outcome" => "done",
           "reason" => "Done."
         })},
        {"custody deposit into #{area}", "custody",
         w.(%{"action" => "deposit", "area" => area, "name" => "a.md", "text" => "hello"})},
        {"custody deposit link into #{area}", "custody",
         w.(%{
           "action" => "deposit",
           "area" => area,
           "title" => "a link",
           "description" => "a note",
           "url" => "https://example.com/a"
         })},
        {"custody share #{area}", "custody",
         w.(%{"action" => "share", "documentId" => id.("doc"), "shareWith" => ["asker"]})},
        {"custody retire #{area}", "custody",
         w.(%{"action" => "retire", "documentId" => id.("doc")})},
        {"handoff send claim #{area}", "handoff",
         w.(%{"action" => "send", "to" => "boss", "text" => "See.", "claimId" => id.("claim")})},
        {"handoff send area #{area}", "handoff",
         w.(%{"action" => "send", "to" => "boss", "text" => "See.", "area" => area})},
        {"handoff send work #{area}", "handoff",
         w.(%{"action" => "send", "to" => "boss", "text" => "See.", "workId" => id.("work")})},
        {"handoff reply #{area}", "handoff",
         w.(%{"action" => "reply", "handoffId" => id.("handoff"), "text" => "Ok."})},
        {"handoff ack #{area}", "handoff",
         w.(%{"action" => "ack", "handoffId" => id.("handoff")})},
        {"skill publish into #{area}", "skill",
         w.(%{
           "action" => "publish",
           "area" => area,
           "name" => "mine",
           "version" => "1.0.0",
           "text" => "x",
           "confirm" => true
         })},
        {"skill report #{area}", "skill",
         w.(%{
           "action" => "report",
           "area" => area,
           "name" => "#{String.downcase(word)}-close",
           "version" => "1.0.0",
           "sha256" => "sha256:" <> String.duplicate("0", 64)
         })},
        {"skill archive #{area}", "skill",
         w.(%{
           "action" => "archive",
           "area" => area,
           "name" => "#{String.downcase(word)}-close",
           "reason" => "Old."
         })},
        {"access revoke #{area}", "access",
         w.(%{
           "action" => "revoke",
           "id" => "agrant_" <> Ecto.UUID.generate(),
           "reason" => "Gone."
         })},
        {"access cancel #{area}", "access",
         w.(%{"action" => "cancel", "id" => "areq_" <> Ecto.UUID.generate()})},
        {"manage_areas visibility #{area}", "manage_areas",
         %{"action" => "update", "areaId" => area, "visibility" => "open"}},
        {"role assign #{area}", "role",
         %{"action" => "assign", "actorId" => "asker", "roles" => ["role:boss"]}},
        {"role update #{area}", "role",
         w.(%{
           "action" => "update",
           "id" => "role:boss",
           "set" => [%{"area" => area, "level" => "read"}]
         })}
      ] ++
      if(area == "comercial",
        do: [],
        else: [
          {"access request #{area}", "access",
           w.(%{"action" => "request", "area" => area, "reason" => "I need it."})}
        ]
      )
  end

  defp file,
    do: %{"name" => "y.md", "mediaType" => "text/markdown", "content" => Base.encode64("hello")}

  @doc "The asker asks for `area` and its owner approves, until `until` if given. Returns the request id."
  def grant(w, area, until \\ nil) do
    %{"id" => id} =
      ok(
        as(w, "asker", "access", %{
          "action" => "request",
          "requestId" => rid(),
          "area" => area,
          "reason" => "To prepare the offer."
        })
      )

    args = %{"requestId" => rid(), "ids" => [id], "action" => "approve"}
    args = if until, do: Map.put(args, "validUntil", DateTime.to_iso8601(until)), else: args
    %{"results" => [%{"ok" => true}]} = ok(as(w, "boss", "decide", args))
    id
  end

  # --- running and comparing ----------------------------------------------------

  @doc """
  Runs the calls (or `only` those whose label `only` keeps) as the asker and returns `[{label, answer}]`,
  each answer with what differs between two worlds by chance (ids, dates, the network) put in one form.
  """
  def run(w, keep \\ fn _ -> true end) do
    refs = refs(w)

    answers =
      for {label, tool, args} <- calls(refs), keep.(label) do
        {label, w |> as("asker", tool, args) |> comparable(label)}
      end

    names = Map.new(refs, fn {name, id} -> {id, "<#{name}>"} end)
    Enum.map(answers, fn {label, answer} -> {label, normalize(answer, w, names)} end)
  end

  # The cursor holds the random id of the last document shown: only whether there is one is compared.
  defp comparable(%{error?: false, body: body} = answer, "custody list page"),
    do: %{answer | body: Map.replace(body, "nextCursor", "<cursor>")}

  defp comparable(%{error?: false, body: %{"nextCursor" => _} = body}, "catch_up page" = label),
    do:
      comparable(
        %{error?: false, body: Map.delete(body, "nextCursor")},
        label <> " without cursor"
      )

  # `nextSince` is compared for real (CH14): the clock is the same in both worlds, but for the microsecond
  # each reading takes, so it is kept to the second, out of reach of what turns dates into `<time>`
  defp comparable(%{error?: false, body: body} = answer, "catch_up" <> _) do
    seconds =
      for key <- ~w(since nextSince), date = body[key], into: %{} do
        {:ok, at, 0} = DateTime.from_iso8601(date)
        {key <> "Second", DateTime.to_unix(at)}
      end

    %{answer | body: Map.merge(body, seconds)}
  end

  defp comparable(answer, _label), do: answer

  @doc "`answer` with its chance parts put in one form."
  def normalize(answer, w, names \\ %{}) do
    answer
    |> JSON.encode!()
    |> replace(names)
    |> String.replace(w.network, "<network>")
    # the code of a case a form opened is drawn at random
    |> String.replace(~r/ form [2-9A-HJKMNP-TV-Z]{6}\b/, " form <code>")
    |> String.replace(~r/\/diagrams\/[A-Za-z0-9._-]+/, "/diagrams/<token>")
    |> String.replace(~r/\/s\/paste#[A-Za-z0-9._<>-]+/, "/s/paste#<link>")
    |> String.replace(
      ~r/\b([a-z]+)_[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/,
      "<\\1>"
    )
    |> String.replace(~r/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/, "<uuid>")
    |> String.replace(~r/\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(\.\d+)?Z/, "<time>")
    |> String.replace(~r/tejente_[A-Za-z0-9_-]{8,}/, "<key>")
    |> JSON.decode!()
    |> ordered()
  end

  defp replace(text, names),
    do: Enum.reduce(names, text, fn {id, name}, acc -> String.replace(acc, id, name) end)

  # lists ordered by random ids (works, entities) differ by chance; their content is what is compared
  defp ordered(%{} = map), do: Map.new(map, fn {k, v} -> {k, ordered(v)} end)

  defp ordered(list) when is_list(list),
    do: list |> Enum.map(&ordered/1) |> Enum.sort_by(&{is_map(&1) && &1["id"], inspect(&1)})

  defp ordered(other), do: other

  @doc "The labels whose answers differ, with both answers: an empty list when nothing does."
  def differences(a, b) do
    assert Enum.map(a, &elem(&1, 0)) == Enum.map(b, &elem(&1, 0))

    for {{label, x}, {_, y}} <- Enum.zip(a, b), x != y, do: {label, x, y}
  end
end
