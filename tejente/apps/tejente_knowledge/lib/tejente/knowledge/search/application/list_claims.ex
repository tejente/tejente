defmodule Tejente.Knowledge.Search.Application.ListClaims do
  @moduledoc """
  list_claims (ADR-042): enumerate the claims the actor can see, to audit, clean
  or export an area without guessing by meaning. Read-only, no events, no usage
  record. Proposed and rejected claims are not listed: they live in the review
  queue (`explore :to_review`).

  `cmd`: `area`, `states` (default `[:active]`), `claim_type`, `tag`, `keywords`,
  `from` and `until` (both inclusive, over `valid_from`), `limit` (1–100, default
  20) and `cursor` (the `next_cursor` of the previous page). `keywords` are
  literal: every one must appear in the text or in a tag, whatever its case or
  accents, even as part of a word (the `ñ` stays a letter of its own).

  The claims are read as light rows (`ClaimRow`), filtered in the database only by what gives the same
  result there, and only those of the page are loaded whole (PF30–PF32). Who sees each one is decided by
  `Context.can_see?` over the rows, and the keywords are compared here.

  The web adds (VF3), all optional: `author`, `expiry` (`:in_30d`, `:in_90d`, `:expired`, `:none`),
  `search_source` (the keywords also reach the source), `sort` (`:recent`, `:expiry`, `:used`,
  `:text`; its `cursor` is its own) and `with_usage` (each claim says how many questions it answered
  in the last year). Without them the answer is the one agents have always had.

  Returns `{:ok, %{claims, total, next_cursor}}` in the order the claims were
  first written; `total` counts every match, not only this page. Or
  `{:error, %DomainError{}}`.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps, Page}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @states [:active, :suspect, :disputed, :expired, :historical, :archived]
  @default_limit 20
  @max_limit 100
  @year_seconds 365 * 86_400
  # Sorts after any real instant: what has no date goes last.
  @never 9_999_999_999_999_999

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd \\ %{}, _opts \\ %{}),
    do: Context.run(fn -> Deps.reading(d, fn -> list_claims(d, actor_id, cmd) end) end)

  defp list_claims(d, actor_id, cmd) do
    actor = Context.resolve!(d, actor_id)
    limit = limit!(cmd)
    states = states!(cmd)
    if cmd[:area] && !Context.can_see_area?(d, actor, cmd.area), do: unknown_area!(cmd.area)

    words = words(cmd[:keywords])
    now = Context.now(d)

    # A light row of each claim the database cannot leave out, in order of first save: the cursor keeps its
    # place even when its claim has left the filter since the previous page. Who sees each one and the
    # keywords are decided here, on the rows (PF30, PF31).
    rows = d.claims.list_rows(d.scope, row_filter(d, actor, states, words, cmd, now))
    visible? = &(&1.kind == :claim and Context.can_see?(d, actor, &1))
    matches? = &(visible?.(&1) and wanted?(&1, states, words, cmd, now))
    counts = counts(d, cmd, now)
    {shown, next} = page(rows, cmd, {visible?, matches?, counts}, limit)

    %{
      claims:
        Enum.map(load(d, shown, cmd, matches?), &with_usage(item(&1), counts, cmd[:with_usage])),
      total: Enum.count(rows, matches?),
      next_cursor: next
    }
  end

  # Only the claims of the page are loaded whole. One that changed since its row was read is shown only if it
  # still matches, so nobody is shown what it became and may not see; the page is then shorter.
  defp load(d, shown, cmd, matches?) do
    d.claims.get_many(d.scope, Enum.map(shown, & &1.id))
    |> Enum.filter(&(cmd[:area] in [nil, &1.area] and matches?.(&1)))
  end

  # What the database leaves out: never a claim `matches?` would keep.
  defp row_filter(d, actor, states, words, cmd, now) do
    %{
      areas: Context.readable_areas(d, actor, cmd[:area] && [cmd.area]),
      states: MapSet.to_list(states),
      claim_type: cmd[:claim_type],
      author: cmd[:author],
      tag: cmd[:tag],
      ends: ends(cmd[:expiry], now),
      from: cmd[:from],
      until: cmd[:until],
      keep: if(cmd[:sort] == nil, do: cursor_id(cmd[:cursor])),
      words?: words != [] or cmd[:sort] == :text
    }
    |> Context.compact()
  end

  defp cursor_id(cursor) do
    if is_binary(cursor) and String.valid?(cursor), do: cursor
  end

  defp ends(nil, _now), do: nil
  defp ends(:none, _now), do: :never
  defp ends(:expired, now), do: {:ended, now}
  defp ends(:in_30d, now), do: ending(now, 30)
  defp ends(:in_90d, now), do: ending(now, 90)

  # a second wider on each side: `within?/3` counts whole seconds
  defp ending(now, days),
    do: {:within, DateTime.add(now, -1, :second), DateTime.add(now, days * 86_400 + 1, :second)}

  defp wanted?(c, states, words, cmd, now) do
    matches?(c, states, cmd) and mentions?(c, words, cmd) and expiring?(c, cmd[:expiry], now)
  end

  # Without `sort`, the order they were written, with the claim id as cursor.
  defp page(all, cmd, {visible?, matches?, counts}, limit) do
    case cmd[:sort] do
      nil -> written_order(all, cmd, visible?, matches?, limit)
      sort -> sorted(Enum.filter(all, matches?), sort, counts, cmd[:cursor], limit)
    end
  end

  defp written_order(all, cmd, visible?, matches?, limit) do
    page = all |> after_cursor!(cmd[:cursor], visible?) |> Enum.filter(matches?)
    {shown, rest} = Enum.split(page, limit)
    {shown, if(rest != [], do: List.last(shown).id)}
  end

  # The cursor holds the sort key of the last claim shown.
  defp sorted(claims, sort, counts, cursor, limit) do
    from = cursor && Page.cursor!(sort, cursor)

    keyed =
      claims
      |> Enum.map(&{key(&1, sort, counts), &1})
      |> Enum.sort_by(&elem(&1, 0))
      |> Enum.filter(fn {key, _} -> is_nil(from) or key > from end)

    {shown, rest} = Enum.split(keyed, limit)
    next = if rest != [], do: Page.encode(sort, shown |> List.last() |> elem(0))
    {Enum.map(shown, &elem(&1, 1)), next}
  end

  defp key(c, :recent, _counts), do: {-stamp(c.valid_from, 0), c.id}
  defp key(c, :expiry, _counts), do: {stamp(c.valid_until, @never), c.id}
  defp key(c, :used, counts), do: {-Map.get(counts, c.id, 0), c.id}
  defp key(c, :text, _counts), do: {fold(c.text), c.id}

  defp stamp(nil, missing), do: missing
  defp stamp(at, _missing), do: DateTime.to_unix(at, :microsecond)

  # Read only when an order or the page needs it.
  defp counts(d, cmd, now) do
    if cmd[:sort] == :used or cmd[:with_usage],
      do: d.usage.answer_counts(d.scope, DateTime.add(now, -@year_seconds, :second)),
      else: %{}
  end

  defp with_usage(item, counts, true), do: Map.put(item, :answered, Map.get(counts, item.id, 0))
  defp with_usage(item, _counts, _), do: item

  defp expiring?(_c, nil, _now), do: true
  defp expiring?(c, :none, _now), do: c.valid_until == nil

  defp expiring?(c, :expired, now),
    do:
      c.state == :expired or
        (c.valid_until != nil and DateTime.compare(c.valid_until, now) == :lt)

  defp expiring?(c, :in_30d, now), do: within?(c, 30, now)
  defp expiring?(c, :in_90d, now), do: within?(c, 90, now)

  defp within?(%{valid_until: nil}, _days, _now), do: false

  defp within?(c, days, now) do
    left = DateTime.diff(c.valid_until, now)
    left >= 0 and left <= days * 86_400
  end

  defp unknown_area!(id), do: Context.fail!(:not_found, "Area #{id} not found")

  defp limit!(cmd) do
    limit = cmd[:limit] || @default_limit

    if not is_integer(limit) or limit < 1 or limit > @max_limit,
      do: Context.fail!(:invalid_limit, "limit must be between 1 and #{@max_limit}")

    limit
  end

  defp states!(cmd) do
    states = if cmd[:states] in [nil, []], do: [:active], else: cmd.states

    case Enum.find(states, &(&1 not in @states)) do
      nil -> MapSet.new(states)
      state -> Context.fail!(:invalid_input, states_message(state))
    end
  end

  @review_states ~w(proposed pending rejected)

  # The allowed states, and where the ones a claim never is in this list live (ADR-049).
  defp states_message(state) do
    message = "states has #{inspect(to_string(state))}. Allowed: #{Enum.join(@states, ", ")}."

    if to_string(state) in @review_states,
      do:
        message <>
          " Proposals and rejected claims are not listed: read them with explore mode to_review.",
      else: message
  end

  defp after_cursor!(claims, nil, _visible?), do: claims

  # A claim the actor cannot see is not a cursor, so it cannot be probed for.
  defp after_cursor!(claims, cursor, visible?) do
    case Enum.split_while(claims, &(&1.id != cursor)) do
      {_, [found | rest]} ->
        if visible?.(found), do: rest, else: invalid_cursor!()

      {_, []} ->
        invalid_cursor!()
    end
  end

  defp invalid_cursor!,
    do: Context.fail!(:invalid_cursor, "Unknown cursor: start again without one")

  defp matches?(c, states, cmd) do
    MapSet.member?(states, c.state) and of_type?(c, cmd[:claim_type]) and
      tagged?(c, cmd[:tag]) and since?(c, cmd[:from]) and up_to?(c, cmd[:until]) and
      by?(c, cmd[:author])
  end

  defp words(keywords),
    do: for(k <- keywords || [], w = fold(String.trim(k)), w != "", do: w)

  defp by?(c, author), do: author == nil or c.author == author

  defp mentions?(_c, [], _cmd), do: true

  defp mentions?(c, words, cmd) do
    source = if cmd[:search_source], do: [c.source.location], else: []
    haystack = fold(Enum.join([c.text | c.tags || []] ++ source, "\n"))
    Enum.all?(words, &String.contains?(haystack, &1))
  end

  # Lower case without acute, grave, circumflex and diaeresis marks; the tilde of `ñ` stays.
  defp fold(text) do
    text
    |> String.normalize(:nfd)
    |> String.replace(~r/[\x{0300}-\x{0302}\x{0308}]/u, "")
    |> String.downcase()
  end

  defp of_type?(c, type), do: type == nil or c.type == type
  defp tagged?(c, tag), do: tag == nil or tag in (c.tags || [])

  # A claim without `valid_from` matches no date filter.
  defp since?(_c, nil), do: true
  defp since?(c, from), do: c.valid_from != nil and DateTime.compare(c.valid_from, from) != :lt
  defp up_to?(_c, nil), do: true
  defp up_to?(c, until), do: c.valid_from != nil and DateTime.compare(c.valid_from, until) != :gt

  defp item(c) do
    %{
      id: c.id,
      text: c.text,
      type: c.type,
      state: c.state,
      area: c.area,
      owner: c.owner,
      author: c.author,
      tags: c.tags || [],
      version: c.version,
      valid_from: c.valid_from,
      valid_until: c.valid_until,
      source: %{location: c.source.location}
    }
  end
end
