defmodule Tejente.Knowledge.Cases.Application.Get do
  @moduledoc """
  workflow case-get (WF19, WF21, WF22): one case by `id`, with each phase it reached and what hangs from it. A
  case of an area the actor cannot see is `not_found`. A case a form opened adds `form` (FM47, FM48).

  For the edge only: `with_diagram` adds the phases of its version, and `with_titles` (the types whose titles
  the caller may read: `:claim`, `:document`, `:pointer`, `:work`, `:gap`, `:entity`) the title of each
  attachment of those types that the actor already sees, and the state of works and gaps (WF72).
  `with_history_titles` gives the same to the `attached` and `detached` entries of the history.
  """
  alias Tejente.Knowledge.Cases.Application.Support
  alias Tejente.Knowledge.Forms.Application.Beside
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> get(d, actor_id, cmd) end)

  defp get(d, actor_id, cmd) do
    actor = Context.resolve!(d, actor_id)
    c = Support.visible!(d, actor, cmd[:id], d.scope)

    view =
      Support.view(d, actor, c, cmd[:with_titles] || [], cmd[:with_history_titles] == true)

    view =
      case Beside.of_case(d, actor, c.id) do
        nil -> view
        form -> Map.put(view, :form, form)
      end

    if cmd[:with_diagram],
      do: Map.put(view, :diagram, Support.diagram(d, c)),
      else: view
  end
end
