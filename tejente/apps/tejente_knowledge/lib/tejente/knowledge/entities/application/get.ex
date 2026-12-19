defmodule Tejente.Knowledge.Entities.Application.Get do
  @moduledoc """
  entity get (EN9, SPRINT-022): one entity with its fields, its whole history and what hangs on it: up to 20
  active claims, open works and open gaps the actor sees, each with its total. What the actor does not see is
  not there and not counted, and neither is its entry in the history. An entity in an area the actor cannot see does not exist for them: `not_found`,
  the same answer as for a missing one.

  `pointers` is the list of the active pointers the actor sees that the entity is linked to or is the destination
  of (PT22): where its live data is and how to get there, never the data.

  The id of an entity that was merged answers the one that survived, with `redirected_from` and a notice.
  """
  alias Tejente.Knowledge.Entities.Application.{Support, Targets}
  alias Tejente.Knowledge.Pointers.Application.Answers
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @shown 20

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> get(d, actor_id, cmd) end)

  defp get(d, actor_id, cmd) do
    actor = Context.resolve!(d, actor_id)
    {entity, redirected_from} = Support.current!(d, actor, cmd[:id], d.scope)

    entity
    |> Support.view(history: true)
    |> Map.update!(:history, &Enum.filter(&1, fn entry -> seen?(d, actor, entry) end))
    |> Map.put(:hanging, Targets.hanging(d, actor, entity.id, @shown))
    |> Map.put(:pointers, Answers.for_entity(d, actor, entity))
    |> redirected(redirected_from, entity)
  end

  # A link the reader cannot see leaves no trace in what they read, the history included.
  defp seen?(d, actor, %{kind: kind, detail: %{type: type, target: id}})
       when kind in [:linked, :unlinked],
       do: match?({:ok, _}, Targets.fetch(d, actor, type, id))

  defp seen?(_d, _actor, _entry), do: true

  defp redirected(view, nil, _entity), do: view

  defp redirected(view, from, entity) do
    Map.merge(view, %{
      redirected_from: from,
      notice:
        "#{from} was merged into #{entity.id}: this is the entity that survived; use #{entity.id} from now on."
    })
  end
end
