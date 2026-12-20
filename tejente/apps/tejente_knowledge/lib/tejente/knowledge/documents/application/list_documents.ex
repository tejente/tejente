defmodule Tejente.Knowledge.Documents.Application.ListDocuments do
  @moduledoc """
  CU2, CU11: the documents the actor may see, newest first. `cmd`: `area`, `shared_with_me`,
  `since` (latest version on or after), `tag`, `keywords` (over the title, the tags and the file name,
  ignoring case and accents; all of them, or any with `match: :any`), `limit` (1–100, default 20) and
  `cursor`.

  The web adds (FD1–FD3), all optional; without them the answer is the one agents have always had
  (newest first, the id of the last document as cursor):
  - `media_type` (the media type of the latest version), `unread` (addressed to the actor and not yet
    downloaded with this key) and `by_my_agents` (the actor deposited a version through an agent key).
  - `sort`: `:recent`, `:title` or `:retention` (soonest end of custody first, those without a date last).
    Its cursor holds the sort key of the last document shown, so documents deposited between two pages
    neither repeat nor hide any, and a cursor of another order is refused.
  - `with_total` adds `total` (every match, not only this page) and `with_types` adds `media_types`:
    `[%{media_type, count}]` of what matches every other filter, so a select of types can be built.
  """
  alias Tejente.Knowledge.Documents.Application.Access
  alias Tejente.Knowledge.Documents.Domain.Document
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.{DomainError, Words}

  @default 20
  @max 100
  @sorts [:recent, :title, :retention]
  # Sorts after any real instant: what has no date goes last.
  @never 9_999_999_999_999_999

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, opts \\ %{}),
    do: Context.run(fn -> list(d, actor_id, cmd, Access.key(opts)) end)

  defp list(d, actor_id, cmd, key) do
    sort = sort!(cmd[:sort])
    limit = limit!(cmd[:limit])
    actor = Context.resolve!(d, actor_id)

    in_context =
      d.documents.list(d.scope, %{area: cmd[:area]})
      |> Enum.map(&{&1, Access.viewer(d, actor, &1.area)})
      |> Enum.filter(fn {document, viewer} -> wanted?(document, viewer, cmd, key) end)

    found = Enum.filter(in_context, fn {document, _} -> of_type?(document, cmd[:media_type]) end)
    {page, next} = page(found, sort, cmd[:cursor], limit)

    Context.compact(%{
      documents: Enum.map(page, fn {doc, viewer} -> Access.present(doc, viewer, key) end),
      next_cursor: next,
      total: if(cmd[:with_total], do: length(found)),
      media_types: if(cmd[:with_types], do: types(in_context))
    })
  end

  defp wanted?(document, viewer, cmd, key) do
    Document.visible?(document, viewer) and addressed?(document, viewer, cmd, key) and
      described?(document, cmd) and mentions?(document, cmd[:keywords] || [], cmd[:match])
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

  defp mentions?(_document, [], _match), do: true

  defp mentions?(document, keywords, match) do
    haystack =
      Words.normalize(
        Enum.join([document.title, Document.latest(document).name | document.tags], " ")
      )

    found? = &String.contains?(haystack, Words.normalize(&1))
    if match == :any, do: Enum.any?(keywords, found?), else: Enum.all?(keywords, found?)
  end

  # Without `sort`: newest first, the id of the last document shown as cursor.
  defp page(found, nil, cursor, limit) do
    found =
      Enum.sort_by(found, fn {document, _} -> Document.latest(document).at end, {:desc, DateTime})

    {shown, rest} = found |> after_cursor(cursor) |> Enum.split(limit)
    {shown, if(rest != [], do: elem(List.last(shown), 0).id)}
  end

  defp page(found, sort, cursor, limit) do
    from = cursor && decode!(sort, cursor)

    keyed =
      found
      |> Enum.map(fn {document, _} = item -> {key(document, sort), item} end)
      |> Enum.sort_by(&elem(&1, 0))
      |> Enum.filter(fn {key, _} -> is_nil(from) or key > from end)

    {shown, rest} = Enum.split(keyed, limit)
    next = if rest != [], do: encode(sort, shown |> List.last() |> elem(0))
    {Enum.map(shown, &elem(&1, 1)), next}
  end

  defp key(document, :recent),
    do: {-DateTime.to_unix(Document.latest(document).at, :microsecond), document.id}

  defp key(document, :title), do: {Words.normalize(document.title), document.id}

  defp key(document, :retention) do
    until = document.retain_until && DateTime.to_unix(document.retain_until, :microsecond)
    {until || @never, document.id}
  end

  defp limit!(nil), do: @default
  defp limit!(n) when is_integer(n) and n >= 1 and n <= @max, do: n
  defp limit!(_), do: Context.fail!(:invalid_input, "limit must be between 1 and #{@max}")

  defp sort!(nil), do: nil
  defp sort!(sort) when sort in @sorts, do: sort

  defp sort!(_sort),
    do: Context.fail!(:invalid_input, "sort is #{Enum.join(@sorts, ", ")}")

  defp encode(sort, key),
    do: Base.url_encode64(:erlang.term_to_binary({sort, key}), padding: false)

  defp decode!(sort, cursor) do
    with true <- is_binary(cursor),
         {:ok, bin} <- Base.url_decode64(cursor, padding: false),
         {^sort, key} <- safe_term(bin) do
      key
    else
      _ -> Context.fail!(:invalid_cursor, "Unknown cursor: start again without one")
    end
  end

  defp safe_term(bin) do
    :erlang.binary_to_term(bin, [:safe])
  rescue
    ArgumentError -> :error
  end

  defp after_cursor(found, nil), do: found

  defp after_cursor(found, cursor) do
    case Enum.drop_while(found, fn {document, _} -> document.id != cursor end) do
      [_ | rest] -> rest
      [] -> []
    end
  end
end
