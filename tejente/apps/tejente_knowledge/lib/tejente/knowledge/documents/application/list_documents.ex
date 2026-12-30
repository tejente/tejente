defmodule Tejente.Knowledge.Documents.Application.ListDocuments do
  @moduledoc """
  CU2, CU11: the documents the actor may see, newest first. `cmd`: `area`, `shared_with_me`,
  `since` (latest version on or after), `tag`, `keywords` (CU37: split into words, looked for in the
  title, the file name of the latest version, the description and the tags, ignoring case and accents;
  all of them, or any with `match: :any`; without a letter or a number they filter nothing;
  `without_description: true` leaves the description out, as the related documents of a question do),
  `limit` (1–100, default 20) and `cursor`.

  The web adds (FD1–FD3), all optional; without them the answer is the one agents have always had
  (newest first, the id of the last document as cursor):
  - `media_type` (the media type of the latest version), `unread` (addressed to the actor and not yet
    downloaded with this key) and `by_my_agents` (the actor deposited a version through an agent key).
  - `sort`: `:recent`, `:title` or `:retention` (soonest end of custody first, those without a date last).
    Its cursor holds the sort key of the last document shown, so documents deposited or retired between
    two pages neither repeat nor hide any, and a cursor of another order or list is refused.
  - `with_total` adds `total` (every match, not only this page) and `with_types` adds `media_types`:
    `[%{media_type, count}]` of what matches every other filter, so a select of types can be built.

  The documents are read as light rows (`DocumentRow`), and only those of the page are loaded whole
  (PF34, PF36). Who sees each one is decided by `Document` over the rows.
  """
  alias Tejente.Knowledge.Documents.Application.Access
  alias Tejente.Knowledge.Documents.Domain.Document
  alias Tejente.Knowledge.Shared.Application.{Context, Deps, Page}
  alias Tejente.Knowledge.Shared.Domain.{DomainError, Words}

  @default 20
  @max 100
  @sorts [:recent, :title, :retention]
  # A list of its own in the cursor: `list_claims` also sorts by `:recent`.
  @tags %{recent: :documents_recent, title: :documents_title, retention: :documents_retention}
  # No instant of ours is this far from 1970, in microseconds.
  @furthest 1_000_000_000_000_000_000
  # Sorts after any real instant: what has no date goes last.
  @never 9_999_999_999_999_999

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, opts \\ %{}),
    do: Context.run(fn -> Deps.reading(d, fn -> list(d, actor_id, cmd, Access.key(opts)) end) end)

  defp list(d, actor_id, cmd, key) do
    sort = sort!(cmd[:sort])
    limit = Page.limit!(cmd[:limit], @default, @max)
    actor = Context.resolve!(d, actor_id)

    asked = %{
      area: cmd[:area],
      description: words(cmd[:keywords]) != [] and !cmd[:without_description],
      downloads: !!cmd[:unread]
    }

    in_context =
      d.documents.list_rows(d.scope, asked)
      |> Enum.map(&{&1, Access.viewer(d, actor, &1.area)})
      |> Enum.filter(fn {document, viewer} -> wanted?(document, viewer, cmd, key) end)

    found = Enum.filter(in_context, fn {document, _} -> of_type?(document, cmd[:media_type]) end)
    {page, next} = page(found, sort, cmd[:cursor], limit)

    Context.compact(%{
      documents: load(d, actor, page, cmd, key),
      next_cursor: next,
      total: if(cmd[:with_total], do: length(found)),
      media_types: if(cmd[:with_types], do: types(in_context))
    })
  end

  # Only the documents of the page are loaded whole. One that changed since its row was read is shown only if
  # it still matches, so nobody is shown what it became and may not see; the page is then shorter.
  defp load(d, actor, page, cmd, key) do
    ids = Enum.map(page, fn {row, _} -> row.id end)
    whole = Map.new(d.documents.get_many(d.scope, ids), &{&1.id, &1})

    Enum.flat_map(page, fn {row, _} ->
      with %{} = document <- whole[row.id],
           true <- cmd[:area] in [nil, document.area],
           viewer = Access.viewer(d, actor, document.area),
           true <- wanted?(document, viewer, cmd, key) and of_type?(document, cmd[:media_type]) do
        [Access.present(document, viewer, key)]
      else
        _ -> []
      end
    end)
  end

  defp wanted?(document, viewer, cmd, key) do
    Document.visible?(document, viewer) and addressed?(document, viewer, cmd, key) and
      described?(document, cmd) and mentions?(document, words(cmd[:keywords]), cmd)
  end

  # Who the document is for and who put it there.
  defp addressed?(document, viewer, cmd, key) do
    (!cmd[:shared_with_me] or Document.addressed_to?(document, viewer)) and
      (!cmd[:unread] or Document.pending?(document, viewer, key)) and
      (!cmd[:by_my_agents] or by_agent?(document, viewer))
  end

  defp described?(document, cmd) do
    (!cmd[:tag] or cmd.tag in document.tags) and
      (!cmd[:since] or DateTime.compare(Document.latest(document).at, cmd.since) != :lt)
  end

  defp by_agent?(document, viewer),
    do: Enum.any?(document.versions, &(&1.by == viewer.id and &1.key != "web"))

  defp of_type?(_document, nil), do: true
  defp of_type?(document, type), do: Document.latest(document).media_type == type

  defp types(found) do
    found
    |> Enum.frequencies_by(fn {document, _} -> Document.latest(document).media_type end)
    |> Enum.map(fn {type, count} -> %{media_type: type, count: count} end)
    |> Enum.sort_by(&{-&1.count, &1.media_type})
  end

  defp words(keywords), do: Enum.flat_map(keywords || [], &Words.split/1)

  defp mentions?(_document, [], _cmd), do: true

  defp mentions?(document, words, cmd) do
    description = if !cmd[:without_description], do: document.description
    written = [document.title, Document.latest(document).name, description | document.tags]
    haystack = Words.normalize(Enum.join(written, " "))
    found? = &String.contains?(haystack, &1)
    if cmd[:match] == :any, do: Enum.any?(words, found?), else: Enum.all?(words, found?)
  end

  # Without `sort`: newest first, the id of the last document shown as cursor.
  defp page(found, nil, cursor, limit) do
    found =
      Enum.sort_by(found, fn {document, _} -> Document.latest(document).at end, {:desc, DateTime})

    {shown, rest} = found |> after_cursor(cursor) |> Enum.split(limit)
    {shown, if(rest != [], do: elem(List.last(shown), 0).id)}
  end

  defp page(found, sort, cursor, limit) do
    from = Page.cursor!(@tags[sort], cursor, &position?(sort, &1))

    keyed =
      found
      |> Enum.map(fn {document, _} = item -> {key(document, sort), item} end)
      |> Enum.sort_by(&elem(&1, 0))
      |> Enum.filter(fn {key, _} -> is_nil(from) or key > from end)

    {shown, rest} = Enum.split(keyed, limit)
    next = if rest != [], do: Page.encode(@tags[sort], shown |> List.last() |> elem(0))
    {Enum.map(shown, &elem(&1, 1)), next}
  end

  defp key(document, :recent),
    do: {-DateTime.to_unix(Document.latest(document).at, :microsecond), document.id}

  defp key(document, :title), do: {Words.normalize(document.title), document.id}

  defp key(document, :retention) do
    until = document.retain_until && DateTime.to_unix(document.retain_until, :microsecond)
    {until || @never, document.id}
  end

  defp position?(:title, {title, id}), do: is_binary(title) and is_binary(id)

  defp position?(_by_instant, {at, id}),
    do: is_integer(at) and abs(at) <= @furthest and is_binary(id)

  defp position?(_sort, _key), do: false

  defp sort!(nil), do: nil
  defp sort!(sort) when sort in @sorts, do: sort

  defp sort!(_sort),
    do: Context.fail!(:invalid_input, "sort is #{Enum.join(@sorts, ", ")}")

  defp after_cursor(found, nil), do: found

  defp after_cursor(found, cursor) do
    case Enum.drop_while(found, fn {document, _} -> document.id != cursor end) do
      [_ | rest] -> rest
      [] -> []
    end
  end
end
