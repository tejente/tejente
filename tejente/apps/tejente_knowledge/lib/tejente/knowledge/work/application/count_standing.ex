defmodule Tejente.Knowledge.Work.Application.CountStanding do
  @moduledoc """
  How many standing works (open, in progress, blocked) the actor sees: the counter of the nav, asked for at
  every change of the network, so it counts without loading them. The same number as the `total` of `Search`
  for those states.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Work.Domain.Work

  @spec run(Deps.t(), String.t()) :: {:ok, non_neg_integer()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id) do
    Context.run(fn ->
      actor = Context.resolve!(d, actor_id)
      seen = for a <- d.areas.tree(d.scope, nil), Context.can_see_area?(d, actor, a.id), do: a.id

      d.scope |> d.work.count_by_area(seen, Work.standing()) |> Map.values() |> Enum.sum()
    end)
  end
end
