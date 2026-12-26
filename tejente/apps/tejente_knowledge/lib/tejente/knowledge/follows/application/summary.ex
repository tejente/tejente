defmodule Tejente.Knowledge.Follows.Application.Summary do
  @moduledoc """
  The whole story of a finished case for its mail (WF52, ADR-125), made when sending: each phase it reached,
  the visit, who closed and approved it, the result, how long it took and the total. Only for who sees the area
  of the case then, and nothing else of it: no work, claim, document or pointer.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}

  @doc "The summary of the case `id` for `actor`, or nil when they cannot see it."
  def of(%Deps{} = d, actor, id) do
    with %{ended_at: ended} = c when ended != nil <- id && d.cases.get(d.scope, id),
         true <- Context.can_see_area?(d, actor, c.area) do
      %{
        steps: Enum.map(c.steps, &step(&1, ended)),
        total_seconds: DateTime.diff(ended, c.created_at)
      }
    else
      _ -> nil
    end
  end

  defp step(step, ended) do
    step
    |> Map.take([:phase, :visit, :closed_by, :approved_by, :outcome, :branch])
    |> Map.put(:duration_seconds, DateTime.diff(step.closed_at || ended, step.opened_at))
    |> Context.compact()
  end
end
