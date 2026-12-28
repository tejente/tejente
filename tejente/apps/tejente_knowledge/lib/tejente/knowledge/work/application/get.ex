defmodule Tejente.Knowledge.Work.Application.Get do
  @moduledoc """
  work get (request 17, WK5): one work with its links (those the reader sees) and its whole history.
  A work in an area the actor cannot see does not exist for them: `not_found`.
  It adds its `notes`, newest first (WK25): 10, or `limit` up to 100, with `notes_total` (removed ones
  included) and `next_cursor` while there are older ones, which `cursor` asks for.
  The work of a phase adds `case` (`id`, `phase`, `branches`, `requires_approval`): what closing it asks for.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps, Page}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Work.Application.Support
  alias Tejente.Knowledge.Work.Domain.WorkNote

  @notes 10
  @max_notes 100

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> get(d, actor_id, cmd) end)

  defp get(d, actor_id, cmd) do
    actor = Context.resolve!(d, actor_id)
    work = Support.visible!(d, actor, cmd[:id], d.scope)
    view = Map.merge(Support.view(d, actor, work, history: true), notes(d, work, cmd))

    case d.closing.asks(d, work) do
      nil -> view
      asks -> Map.put(view, :case, asks)
    end
  end

  defp notes(d, work, cmd) do
    limit = Page.limit!(cmd[:limit], @notes, @max_notes)
    id = work.id

    before =
      Page.cursor!(:work_notes, cmd[:cursor], &match?({^id, n} when is_integer(n), &1))

    page = d.work_notes.page(d.scope, id, before && elem(before, 1), limit + 1)
    {shown, older} = Enum.split(page, limit)

    result = %{
      notes: Enum.map(shown, &note_view/1),
      notes_total: d.work_notes.count(d.scope, id)
    }

    if older == [],
      do: result,
      else: Map.put(result, :next_cursor, Page.encode(:work_notes, {id, List.last(shown).n}))
  end

  # a removed note has no text, and one written on the web no agent
  defp note_view(%WorkNote{} = note),
    do:
      note
      |> Map.from_struct()
      |> Map.drop([:work_id, :n])
      |> Context.compact()
end
