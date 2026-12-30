defmodule Tejente.Knowledge.Work.Application.Get do
  @moduledoc """
  work get (request 17, WK5): one work with its links (those the reader sees) and its whole history.
  A work in an area the actor cannot see does not exist for them: `not_found`.
  It adds its `notes`, newest first (WK25): 10, or `limit` up to 100, with `notes_total` (removed ones
  included) and `next_cursor` while there are older ones, which `cursor` asks for.
  It adds `waiting`, `depends_on`, `dependents` (and `waiting_on_hidden`, WK38), only of what the actor sees.
  The work of a phase adds `case` (`id`, `phase`, `branches`, `requires_approval`): what closing it asks for.
  That of a case a form opened adds `form` (FM47, FM48), with the data only for who may read it.
  """
  alias Tejente.Knowledge.Forms.Application.Beside
  alias Tejente.Knowledge.Shared.Application.{Context, Deps, Page}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Work.Application.{Support, Waiting}
  alias Tejente.Knowledge.Work.Domain.WorkNote

  @notes 10
  @max_notes 100

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> get(d, actor_id, cmd) end)

  defp get(d, actor_id, cmd) do
    actor = Context.resolve!(d, actor_id)
    work = Support.visible!(d, actor, cmd[:id], d.scope)
    {waits, history} = Waiting.detail(d, actor, work)

    view =
      d
      |> Support.view(actor, work, history: true)
      |> Map.put(:history, history)
      |> Map.merge(waits)
      |> Map.merge(notes(d, work, cmd))

    view =
      case d.closing.asks(d, work) do
        nil -> view
        asks -> Map.put(view, :case, asks)
      end

    case work.case_id && Beside.of_case(d, actor, work.case_id) do
      nil -> view
      form -> Map.put(view, :form, form)
    end
  end

  defp notes(d, work, cmd) do
    limit = Page.limit!(cmd[:limit], @notes, @max_notes)
    id = work.id

    # a forged place past what the column holds would reach the database
    place? = &(is_integer(&1) and &1 in 1..WorkNote.max_per_work())
    before = Page.cursor!(:work_notes, cmd[:cursor], &match_cursor?(&1, id, place?))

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

  defp match_cursor?({id, n}, id, place?), do: place?.(n)
  defp match_cursor?(_key, _id, _place?), do: false

  # a removed note has no text, and one written on the web no agent
  defp note_view(%WorkNote{} = note),
    do:
      note
      |> Map.from_struct()
      |> Map.drop([:work_id, :n])
      |> Context.compact()
end
