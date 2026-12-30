defmodule Tejente.Knowledge.Work.Application.Search do
  @moduledoc """
  work search (request 17, WK4, WK5, W13): the works of the areas the actor sees, newest first, in pages.

  `cmd`: `area` or `areas` (both together are the union), `states`, `assignee` (`"me"` or an actor id),
  `author`, `priority`, `text` (the words of the title and the description, ignoring case and accents),
  `due_before`, `waiting` (WK30: true for the ones that wait for another, false for the rest), `link` (the id of what it links to), `phase` (WK23: the works of that phase of a case, the whole name ignoring case and accents),
  `limit` (1–100, default 20) and `cursor`. An area the actor cannot see is `area_not_found`, the same answer
  as for one that does not exist.

  Returns `{:ok, %{works, total, next_cursor}}`: `total` counts everything that matches, `next_cursor` is
  there while there is more. The cursor holds the sort key of the last work shown, so works created or
  changed between two pages do not repeat or hide any.

  The web adds (FT1, FT2, FT6), all optional; without them the answer is the one agents have always had:
  `sort` (`:created`, newest first, the default; or `:due`, the earliest due date first, those without
  one last, ties by creation, with a cursor of its own), `with_overdue` (adds `overdue`: how many of
  everything that matches are standing and past their due date) and `unassigned` (only works nobody has).

  The works are read as light rows (`WorkRow`), only those of the page are loaded whole and what they name
  is read once for all of them (PF34, PF36).
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps, Page}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Work.Application.{Create, Support, Waiting}
  alias Tejente.Knowledge.Work.Domain.Work

  @default 20
  @max 100
  @sorts [:created, :due]
  # Sorts after any real instant: what has no date goes last.
  @never 9_999_999_999_999_999

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd \\ %{}, _opts \\ %{}),
    do: Context.run(fn -> Deps.reading(d, fn -> search(d, actor_id, cmd) end) end)

  defp search(d, actor_id, cmd) do
    actor = Context.resolve!(d, actor_id)
    limit = Page.limit!(cmd[:limit], @default, @max)
    areas = areas!(d, actor, List.wrap(cmd[:areas]) ++ List.wrap(cmd[:area]))
    sort = sort!(cmd[:sort])
    from = Page.cursor!(tag(sort), cmd[:cursor], &is_tuple/1)
    filters = filters(cmd, actor)
    key = &key(&1, sort)

    states = states!(cmd[:states])

    matching =
      d.work.list_rows(d.scope, %{areas: areas, states: states, words?: filters.words != []})
      |> Enum.filter(&matches?(&1, filters))
      |> only_waiting(d, waiting!(cmd[:waiting]))
      |> Enum.sort_by(key)

    page = Enum.filter(matching, &(is_nil(from) or key.(&1) > from))
    {shown, more} = Enum.split(page, limit)

    works = load(d, shown, areas, states, filters)
    loaded = Waiting.load_states(d, Enum.map(works, & &1.id))
    named = Support.named_by(d, works)

    result = %{
      works:
        Enum.map(
          works,
          &Map.merge(
            Support.view(d, actor, &1, named: named),
            Waiting.fields(d, actor, &1, loaded)
          )
        ),
      total: length(matching),
      next_cursor: if(more != [], do: Page.encode(tag(sort), key.(List.last(shown))))
    }

    if cmd[:with_overdue],
      do: Map.put(result, :overdue, Enum.count(matching, &overdue?(&1, Context.now(d)))),
      else: result
  end

  # Only the works of the page are loaded whole. One that changed since its row was read is shown only if it
  # still matches, so nobody is shown what it became and may not see; the page is then shorter.
  defp load(d, shown, areas, states, filters) do
    ids = Enum.map(shown, & &1.id)
    whole = Map.new(d.work.get_many(d.scope, ids), &{&1.id, &1})

    for id <- ids,
        work = whole[id],
        (work && work.area in areas) and (is_nil(states) or work.state in states),
        matches?(work, filters),
        do: work
  end

  defp waiting!(value) when value in [nil, true, false], do: value
  defp waiting!(_value), do: Context.fail!(:invalid_input, "waiting is true or false")

  defp only_waiting(works, _d, nil), do: works

  defp only_waiting(works, d, wanted) do
    waiting = Waiting.waiting_ids(d, works, &Waiting.load_states/2)
    Enum.filter(works, &(MapSet.member?(waiting, &1.id) == wanted))
  end

  defp sort!(nil), do: :created
  defp sort!(sort) when sort in @sorts, do: sort

  defp sort!(_sort),
    do: Context.fail!(:invalid_input, "sort is #{Enum.join(@sorts, ", ")}")

  defp overdue?(%{state: state, due_at: %DateTime{} = due}, now),
    do: state in Work.standing() and DateTime.compare(due, now) == :lt

  defp overdue?(_work, _now), do: false

  defp areas!(d, actor, wanted) do
    visible = for a <- d.areas.tree(d.scope, nil), Context.can_see_area?(d, actor, a.id), do: a.id

    for a <- wanted,
        a not in visible,
        do: Context.fail!(:area_not_found, "Area #{a} not found")

    if wanted == [], do: visible, else: Enum.filter(visible, &(&1 in wanted))
  end

  defp states!(nil), do: nil
  defp states!([]), do: nil

  defp states!(states) do
    states = states |> List.wrap() |> Enum.map(&to_atom/1)

    if Enum.all?(states, &(&1 in Work.states())),
      do: states,
      else: Context.fail!(:invalid_input, "state is #{Enum.join(Work.states(), ", ")}")
  end

  defp to_atom(value) when is_atom(value), do: value

  defp to_atom(value) when is_binary(value),
    do: Enum.find(Work.states(), &(Atom.to_string(&1) == value))

  defp filters(cmd, actor) do
    %{
      assignee: if(cmd[:assignee] == "me", do: actor.id, else: cmd[:assignee]),
      author: cmd[:author],
      priority: cmd[:priority] && to_priority(cmd[:priority]),
      words: words(cmd[:text]),
      due_before: cmd[:due_before] && Create.due!(cmd[:due_before]),
      link: cmd[:link],
      phase: cmd[:phase],
      unassigned: cmd[:unassigned] == true
    }
  end

  defp to_priority(value) do
    priority =
      if is_binary(value),
        do: Enum.find(Work.priorities(), &(Atom.to_string(&1) == value)),
        else: value

    if priority in Work.priorities(),
      do: priority,
      else: Context.fail!(:invalid_input, "priority is #{Enum.join(Work.priorities(), ", ")}")
  end

  defp matches?(work, f) do
    people?(work, f) and what?(work, f) and words_in?(work, f.words)
  end

  defp people?(work, f) do
    (is_nil(f.assignee) or Work.assignee?(work, f.assignee)) and
      (is_nil(f.author) or work.author == f.author) and
      (not f.unassigned or (work.assignees == [] and is_nil(work.system)))
  end

  defp what?(work, f) do
    (is_nil(f.priority) or work.priority == f.priority) and
      (is_nil(f.due_before) or due_before?(work, f.due_before)) and
      (is_nil(f.link) or Enum.any?(work.links, &(&1.id == f.link))) and
      (is_nil(f.phase) or Work.same_phase?(work.phase, f.phase))
  end

  defp due_before?(%{due_at: nil}, _at), do: false
  defp due_before?(%{due_at: due}, at), do: DateTime.compare(due, at) == :lt

  defp words_in?(_work, []), do: true

  defp words_in?(work, words) do
    haystack = Work.normalize_text("#{work.title} #{work.description}")
    Enum.all?(words, &String.contains?(haystack, &1))
  end

  defp words(nil), do: []
  # the same split for the texts and the query
  defp words(text), do: text |> Work.normalize_text() |> String.split(" ", trim: true)

  defp key(%{created_at: at, id: id}, :created), do: {-DateTime.to_unix(at, :microsecond), id}

  defp key(%{created_at: at, due_at: due, id: id}, :due),
    do:
      {(due && DateTime.to_unix(due, :microsecond)) || @never, DateTime.to_unix(at, :microsecond),
       id}

  defp tag(:created), do: :work
  defp tag(:due), do: :work_due
end
