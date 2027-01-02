defmodule Tejente.Knowledge.Entities.Application.WorkNotice do
  @moduledoc """
  The works in progress about the name `entity search` looks for (EN35–EN37, ADR-163), so that an agent does not
  repeat what another one is doing.

  A work matches when it is `in_progress`, in one of the areas the actor sees (`visible`), its title has every
  word of `text`, `name` and `alias`, whole and folded as the names of the entities are, one of those words has
  three letters or more, the key that asks is not the last one that claimed it, and it is not a work only of the
  person who asks. At most two, newest first.

  Nothing a person wrote is in `notice`: the title is data, in its own field.
  """
  alias Tejente.Knowledge.Entities.Domain.Entity
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Work.Domain.Work

  @most 2
  @min_letters 3
  # works are loaded whole by this many, only until there are enough
  @batch 10
  @notice "Somebody is already on this. Read the work (work get) before acting, and do not repeat it."

  @doc "`%{notice, works}`, or nil when there is nothing to say. `asker` is the person who asks and their key."
  @spec about(Deps.t(), [String.t()], map(), %{id: String.t(), key_id: String.t() | nil}) ::
          map() | nil
  def about(%Deps{} = d, visible, cmd, asker) do
    words = words(cmd)

    if Enum.any?(words, &long?/1) do
      case works(d, visible, words, asker) do
        [] -> nil
        works -> %{notice: @notice, works: Enum.map(works, &view(d, &1))}
      end
    end
  end

  defp works(d, visible, words, asker) do
    d.work.list_rows(d.scope, %{areas: visible, states: [:in_progress], words?: true})
    |> Enum.filter(&titled?(&1, words))
    |> Enum.sort_by(&{-DateTime.to_unix(&1.created_at, :microsecond), &1.id})
    |> Stream.chunk_every(@batch)
    |> Stream.flat_map(&load(d, &1))
    # one that changed since its row was read is told only if it still matches
    |> Stream.filter(&(&1.state == :in_progress and &1.area in visible and titled?(&1, words)))
    |> Stream.reject(&(claimed_by?(&1, asker.key_id) or own?(d, &1, asker.id)))
    |> Enum.take(@most)
  end

  # in the order of the rows
  defp load(d, rows) do
    ids = Enum.map(rows, & &1.id)
    whole = Map.new(d.work.get_many(d.scope, ids), &{&1.id, &1})
    for id <- ids, work = whole[id], do: work
  end

  defp words(cmd) do
    [cmd[:text], cmd[:name], cmd[:alias]]
    |> Enum.flat_map(&split/1)
    |> Enum.uniq()
  end

  defp split(text), do: text |> Entity.fold() |> String.split(" ", trim: true)

  defp long?(word), do: length(Regex.scan(~r/\p{L}/u, word)) >= @min_letters

  defp titled?(%{title: title}, words), do: words -- split(title) == []

  # Also once its lease is over: the key that had the work is not "somebody else" on it.
  defp claimed_by?(%{claim: %{key_id: key_id}}, key_id), do: true
  defp claimed_by?(_work, _key_id), do: false

  # Only of the person who asks, and nobody on it now: no agent holds it (another one of theirs would be told), no
  # system has it, and they are its one assignee, or its author when nobody was given it or ever claimed it.
  defp own?(_d, %{system: system}, _id) when not is_nil(system), do: false

  defp own?(d, work, id) do
    is_nil(Work.live_claim(work, Context.now(d), nil, [])) and
      case work.assignees do
        [%{id: only}] -> only == id
        [] -> is_nil(work.claim) and work.author == id
        _several -> false
      end
  end

  defp view(d, work),
    do: %{id: work.id, title: work.title, area: work.area, held_by: held_by(d, work)}

  # The holder of the claim while its lease lasts (WK19), the system that has it (XP2), or its assignees.
  defp held_by(d, work) do
    claim = Work.live_claim(work, Context.now(d), nil, [])

    cond do
      claim -> [%{by: claim.actor_id, agent: claim.key}]
      work.system -> [%{system: system_name(d, work.system)}]
      true -> Enum.map(work.assignees, &%{by: &1.id})
    end
  end

  defp system_name(d, id) do
    system = d.external_systems.get(d.scope, id)
    (system && system.name) || id
  end
end
