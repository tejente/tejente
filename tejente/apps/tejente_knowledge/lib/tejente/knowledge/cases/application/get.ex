defmodule Tejente.Knowledge.Cases.Application.Get do
  @moduledoc """
  workflow case-get (WF19, WF21, WF22): one case by `id`, with each phase it reached and what hangs from it. A
  case of an area the actor cannot see is `not_found`.
  """
  alias Tejente.Knowledge.Cases.Application.Support
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> get(d, actor_id, cmd) end)

  defp get(d, actor_id, cmd) do
    actor = Context.resolve!(d, actor_id)
    c = Support.visible!(d, actor, cmd[:id], d.scope)
    view = Support.view(d, actor, c)

    if cmd[:with_diagram],
      do: Map.put(view, :diagram, Support.diagram(d, c)),
      else: view
  end
end
