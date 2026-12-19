defmodule Tejente.Knowledge.Work.Application.Get do
  @moduledoc """
  work get (request 17, WK5): one work with its links (those the reader sees) and its whole history.
  A work in an area the actor cannot see does not exist for them: `not_found`.
  The work of a phase adds `case` (`id`, `phase`, `branches`, `requires_approval`): what closing it asks for.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Work.Application.Support

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> get(d, actor_id, cmd) end)

  defp get(d, actor_id, cmd) do
    actor = Context.resolve!(d, actor_id)
    work = Support.visible!(d, actor, cmd[:id], d.scope)
    view = Support.view(d, actor, work, history: true)

    case d.closing.asks(d, work) do
      nil -> view
      asks -> Map.put(view, :case, asks)
    end
  end
end
