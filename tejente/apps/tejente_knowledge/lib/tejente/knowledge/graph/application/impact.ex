defmodule Tejente.Knowledge.Graph.Application.Impact do
  @moduledoc """
  impact (web only, MG7): how much a change of a claim would reach — the claims that depend on it,
  directly or not, to the depth `trace` walks. It answers with counts, so a hub with tens of
  thousands of dependents is not loaded claim by claim (MG12); `trace` lists them one by one.

  `cmd`: `id`, `types` (the links to follow, `nil`: all) and `watch` (claims the screen draws).
  Returns `{:ok, %{claims, areas, owners, hidden, marked}}`: `claims`, `areas` and `owners` (sorted)
  are of what the actor sees, `hidden` counts the rest, and `marked` is the set of `watch` that is
  reached and seen. External nodes are not claims. Read-only, no events.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  # the depth `trace` allows: the preview follows the whole cascade
  @depth 10

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> impact(d, actor_id, cmd) end)

  defp impact(d, actor_id, cmd) do
    actor = Context.resolve!(d, actor_id)
    centre = d.claims.get(d.scope, cmd.id)

    unless centre && Context.can_see?(d, actor, centre),
      do: Context.fail!(:not_found, "Claim #{cmd.id} not found")

    reached = d.graph.reach(d.scope, cmd.id, cmd[:types], @depth)
    seen? = &Context.can_see?(d, actor, %{area: &1.area, visibility: &1.visibility})
    {seen, hidden} = d.scope |> d.claims.count_by_access(reached) |> Enum.split_with(seen?)

    %{
      claims: Enum.sum_by(seen, & &1.count),
      areas: seen |> Enum.uniq_by(& &1.area) |> length(),
      owners: seen |> Enum.map(& &1.owner) |> Enum.uniq() |> Enum.sort(),
      hidden: Enum.sum_by(hidden, & &1.count),
      marked: marked(d, cmd[:watch] || [], reached, seen?)
    }
  end

  defp marked(_d, [], _reached, _seen?), do: MapSet.new()

  defp marked(d, watch, reached, seen?) do
    watched = MapSet.intersection(MapSet.new(watch), MapSet.new(reached))

    d.scope
    |> d.claims.facets(MapSet.to_list(watched))
    |> Enum.filter(seen?)
    |> MapSet.new(& &1.id)
  end
end
