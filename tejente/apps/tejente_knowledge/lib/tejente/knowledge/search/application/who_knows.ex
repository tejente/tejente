defmodule Tejente.Knowledge.Search.Application.WhoKnows do
  @moduledoc """
  who_knows (SPRINT-147, ADR-139): whom to ask about a topic or a question, and the gap to leave when the
  network does not answer. It only reads: no gap, no usage entry, no notice. It costs one embedding, as
  `search`, and calls no model.

  `cmd`: `question` and optionally `areas`. `opts`: `entities: false` leaves out the responsibles of the
  entities the question names (the caller does not read entities).

  Returns `{:ok, map}` with:

  * `question` (spaces collapsed, as `report_gap` stores it), `outcome` as `search` decides it, `concrete`
    (whether it is one question fit for a gap) and `answered_by`, the claims that answer;
  * `people`: at most 5 entries counting `owner`, each `%{actor, reasons, anchor}`, where `anchor` is what a
    handoff to them can hang from (`{:claim, id}` or `{:area, id}`, seen by both); `not_shown` says how many
    more there were;
  * `you`: the reasons of the caller, who is never among the people;
  * `owner`: `%{role, area, holders, more_holders}` of the area of the closest claims, or nil;
  * `doors`: as `search` gives them (DS2), with nothing but the area and its owner;
  * `capped`: true when there were more close claims than the 50 that are counted;
  * `gap`: nil when the network answers; else `%{similar, area, role, recordable}`.

  A person is who wrote (WN2): not who imported a document, approved or moved a claim. Only claims the caller
  reads and that the person reads today count for them.
  """
  alias Tejente.Knowledge.Entities.Application.Nodes
  alias Tejente.Knowledge.Search.Application.Search
  alias Tejente.Knowledge.Search.Domain.WhoKnows
  alias Tejente.Knowledge.Shared.Application.{Context, Deps, SimilarGaps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @max_question 2000
  # entries of `people` plus the owner
  @max_entries 5
  @max_holders 5
  # rows of the index looked at to find the claims: those the caller does not read take rows
  @nearest 200
  @max_claims 50
  @counted [:active, :suspect, :disputed, :expired]
  @epoch ~U[1970-01-01 00:00:00Z]

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, opts \\ %{}),
    do: Context.run(fn -> who(d, actor_id, cmd, opts) end)

  defp who(d, actor_id, cmd, opts) do
    question = question!(cmd[:question])
    actor = Context.resolve!(d, actor_id)
    areas = areas(cmd[:areas])
    search = %{question: question, areas: areas}
    r = Search.assess(d, actor, search)
    close = close_claims(d, actor, areas, r.vector)
    claims = Enum.take(close, @max_claims)
    entities = entities(d, actor, question, areas, opts)

    all = WhoKnows.people(responsibles(d, entities), writings(d, actor, claims))
    {mine, others} = Enum.split_with(all, &(&1.actor == actor.id))

    owner = owner(d, actor, claims, areas, entities)
    shown = Enum.take(others, @max_entries - if(owner, do: 1, else: 0))
    doors = Search.doors(d, actor, search, r)

    %{
      question: question,
      outcome: r.outcome,
      concrete: WhoKnows.concrete?(question),
      answered_by: r.answered_by,
      people: Enum.map(shown, &Map.put(&1, :anchor, anchor(&1, claims, entities))),
      not_shown: length(others) - length(shown),
      you: mine |> List.first() |> then(&(&1 && &1.reasons)),
      owner: owner,
      doors: doors,
      capped: length(close) > @max_claims,
      gap: gap(d, actor, question, r, owner, doors)
    }
  end

  # The same form `report_gap` gives a question, so what is prepared here is what it will look for.
  defp question!(question) when is_binary(question) do
    if not text?(question),
      do: Context.fail!(:invalid_input, "The question has characters that are not text")

    if length(String.codepoints(question)) > @max_question,
      do: Context.fail!(:invalid_input, "The question has at most #{@max_question} characters")

    case question |> String.trim() |> String.replace(~r/\s+/u, " ") do
      "" -> Context.fail!(:question_required, "A question is required")
      question -> question
    end
  end

  defp question!(nil), do: Context.fail!(:question_required, "A question is required")
  defp question!(_other), do: Context.fail!(:invalid_input, "The question is a text")

  # An id is not looked up: an unknown area narrows to nothing as a hidden one does, so both answer alike.
  # Nil is every area; an empty list would be every area the actor reads, so ids that are no text leave `""`,
  # which names none.
  defp areas(wanted) when wanted in [nil, []], do: nil

  defp areas(wanted) when is_list(wanted) do
    case wanted |> Enum.filter(&text?/1) |> Enum.uniq() do
      [] -> [""]
      areas -> areas
    end
  end

  defp areas(_other), do: Context.fail!(:invalid_input, "areas is a list of area ids")

  defp text?(id), do: is_binary(id) and String.valid?(id) and not String.contains?(id, <<0>>)

  # The claims the caller reads that come close enough in meaning, closest first.
  defp close_claims(d, actor, areas, vector) do
    case Context.readable_areas(d, actor, areas) do
      [] ->
        []

      readable ->
        filter = %{kinds: [:claim], origins: [:text, :alias]}
        filter = if readable, do: Map.put(filter, :areas, readable), else: filter

        ids =
          d.vectors.nearest(d.scope, vector, @nearest, filter)
          |> Enum.filter(&(&1.score >= d.config.weak_threshold))
          |> Enum.map(& &1.id)

        for c <- d.claims.get_many(d.scope, ids),
            c.kind == :claim and c.state in @counted,
            Context.can_see?(d, actor, c),
            do: c
    end
  end

  defp entities(_d, _actor, _question, _areas, %{entities: false}), do: []

  defp entities(d, actor, question, areas, _opts) do
    d
    |> Nodes.named(actor, question)
    |> Enum.filter(&(is_nil(areas) or &1.area in areas))
  end

  defp responsibles(d, entities) do
    for e <- entities,
        is_binary(e.responsible) and e.responsible != "",
        person = Context.resolve(d, e.responsible),
        person != nil,
        Context.can_see_area?(d, person, e.area),
        do: %{actor: person.id, entity: %{id: e.id, name: e.name}}
  end

  # Who wrote each claim: who proposed it and who proposed each version of it, when they did. An import is
  # nobody's writing, and a move makes no version of its own.
  defp writings(d, actor, claims) do
    versions = versions(d, actor, claims)
    streams = Enum.map(claims, &"claim:#{&1.id}")
    first = d.events.first_of(d.scope, streams, ["ProposalCreated", "ClaimPublished"])

    originals =
      for c <- claims, not imported?(c), is_binary(c.author) do
        %{actor: c.author, claim: c, at: written(first["claim:#{c.id}"], c)}
      end

    of_claim = Map.new(claims, &{&1.id, &1})
    people = readers(d, originals ++ versions)

    for w <- originals ++ versions,
        person = people[w.actor],
        person != nil,
        Context.can_see?(d, person, of_claim[w.claim.id]),
        do: %{actor: w.actor, claim: w.claim.id, at: w.at}
  end

  defp readers(d, writings),
    do: writings |> Enum.map(& &1.actor) |> Enum.uniq() |> Map.new(&{&1, Context.resolve(d, &1)})

  # The approved changes: the candidate each one consumed says who wrote it.
  defp versions(_d, _actor, []), do: []

  defp versions(d, actor, claims) do
    streams = Enum.map(claims, &"claim:#{&1.id}")

    approved =
      for e <- d.events.changes_of(d.scope, streams, ["VersionApproved"], @epoch),
          id = e.data[:candidate],
          is_binary(id),
          into: %{},
          do: {id, e}

    candidates =
      for c <- d.claims.get_many(d.scope, Map.keys(approved)),
          not imported?(c) and is_binary(c.author) and Context.can_see?(d, actor, c),
          do: c

    proposed =
      d.events.first_of(d.scope, Enum.map(candidates, &"claim:#{&1.id}"), ["ProposalCreated"])

    of_claim = Map.new(claims, &{&1.id, &1})

    for c <- candidates,
        "claim:" <> id = approved[c.id].stream do
      at = (proposed["claim:#{c.id}"] || approved[c.id]).at
      %{actor: c.author, claim: of_claim[id], at: at}
    end
  end

  # Without its event (old or purged), the first version still says when its source was taken.
  defp written(%{at: at}, _claim), do: at
  defp written(nil, %{version: 1, source: %{} = source}), do: source[:captured_at]
  defp written(nil, _claim), do: nil

  defp imported?(c), do: c.import != nil or c.origin in [:ingest, :local]

  # The area of the closest claim; else the one area asked for, or that of the first entity named.
  defp owner(d, actor, claims, areas, entities) do
    id =
      case {claims, areas, entities} do
        {[closest | _], _, _} -> closest.area
        {[], [only], _} -> only
        {[], _, [entity | _]} -> entity.area
        _ -> nil
      end

    with true <- id != nil and Context.can_see_area?(d, actor, id),
         %{} = area <- d.areas.get(d.scope, id) do
      holders =
        for(a <- d.access.actors(d.scope), area.owner in a.roles, do: a.id) |> Enum.sort()

      {shown, more} = Enum.split(holders, @max_holders)
      %{role: area.owner, area: area.id, holders: shown, more_holders: length(more)}
    else
      _ -> nil
    end
  end

  # A claim of theirs that counted (both read it), else the area of the entity they answer for.
  defp anchor(%{reasons: reasons}, claims, entities) do
    case Enum.find(reasons, &(&1.reason == :wrote)) do
      %{ids: [id | _]} ->
        {:claim, Enum.find(claims, &(&1.id == id)).id}

      nil ->
        entity_id = hd(reasons).entity_id
        {:area, Enum.find(entities, &(&1.id == entity_id)).area}
    end
  end

  # WN7: what to do with a question the network does not answer. A gap of an area the caller does not read
  # is never shown; a door is where the knowledge is, so its owner gets the gap.
  defp gap(_d, _actor, _question, %{outcome: :answered}, _owner, _doors), do: nil

  defp gap(d, actor, question, r, owner, doors) do
    similar =
      SimilarGaps.find_similar_gap(d, question, r.vector, actor) ||
        SimilarGaps.find_closed_duplicate(d, question, r.vector, actor)

    case similar do
      %{state: state} = gap when state in [:open, :proposed, :predicted] ->
        shown = %{id: gap.id, question: gap.question, area: gap.area, count: gap.count}
        Map.put(destination(d, actor, gap.area), :similar, shown)

      _ ->
        area =
          case doors do
            [door | _] -> door.area
            [] -> owner && owner.area
          end

        Map.put(destination(d, actor, area), :similar, nil)
    end
  end

  # Where a gap would go, and whether `report_gap` would take it there today.
  defp destination(d, actor, id) do
    area = id && d.areas.get(d.scope, id)

    %{
      area: area && area.id,
      role: area && area.owner,
      recordable: Context.writable?(d) and takes?(d, actor, area)
    }
  end

  # With no area `report_gap` infers one from the caller's nearest claims, among which some they do not read
  # take places: what it would infer is not told. So not ready while any area the caller sees is retiring.
  defp takes?(d, actor, nil) do
    not Enum.any?(
      d.areas.tree(d.scope, nil),
      &(&1.status == :retiring and Context.can_see_area?(d, actor, &1.id))
    )
  end

  defp takes?(_d, _actor, area), do: area.status != :retiring
end
