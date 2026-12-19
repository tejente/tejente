defmodule Tejente.Knowledge.Pointers.Application.Get do
  @moduledoc """
  pointer get (PT4, PT9): a pointer with the revision that rules and its history. The revision that waits for the
  owner is shown only to who wrote it and to who can approve in the area (everybody else reads the one that
  rules); the entries of the history that tell of it too. A pointer in an area the actor cannot see, one whose
  destination they cannot see and one that is not public and is not theirs to review do not exist for them:
  `not_found`, the same answer as for a missing one.

  `cmd`: `id`. An active pointer says its `health`; a broken or stale one adds `status` and `instruction` (PT31). A
  broken one gives no `current` to who does not decide in the area, unless it is the card.
  With `opts[:card]` (the screen) it adds `destination_entity` (`id`, `name`, `type`) and `links`: the claims and
  entities hung on it that the actor sees, with their `label` and `use_note`.
  """
  alias Tejente.Knowledge.Entities.Domain.Entity
  alias Tejente.Knowledge.Pointers.Application.{Links, Support}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, opts \\ %{}),
    do: Context.run(fn -> get(d, actor_id, cmd, opts) end)

  defp get(d, actor_id, cmd, opts) do
    actor = Context.resolve!(d, actor_id)
    pointer = Support.visible!(d, actor, cmd[:id], d.scope)

    revisions = d.pointers.revisions(d.scope, pointer.id)
    view = Support.view(d, actor, pointer, revisions, history: true, card: opts[:card])

    if opts[:card], do: Map.merge(view, card(d, actor, pointer)), else: view
  end

  defp card(d, actor, pointer) do
    %Entity{} = entity = Support.destination(d, actor, pointer.destination, d.scope)

    links =
      for link <- d.pointers.links_of(d.scope, pointer.id),
          {:ok, %{area: area, thing: thing}} <-
            [Links.fetch(d, actor, link.from_type, link.from_id, d.scope)] do
        %{
          type: link.from_type,
          id: link.from_id,
          area: area,
          label: label(thing),
          use_note: link.use_note
        }
      end

    %{destination_entity: Map.take(entity, [:id, :name, :type]), links: links}
  end

  defp label(%Entity{name: name}), do: name
  defp label(claim), do: claim.text
end
