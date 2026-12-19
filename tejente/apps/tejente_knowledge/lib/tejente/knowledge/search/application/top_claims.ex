defmodule Tejente.Knowledge.Search.Application.TopClaims do
  @moduledoc """
  top_claims (web only, MG4): the claims of a group of an area that most claims depend on, and what
  needs attention in it. Only the claims shown are loaded whole: the rest is their area, visibility
  and state, and one grouped count of who depends on them (MG12).

  `cmd`: `area`, `group` (as `AreaView`, `nil`: the whole area) and `limit` (1–10, default 10).
  Returns `{:ok, %{claims, total, suspect, open_questions}}`: `claims` with their strip and
  `dependents` (those the member can see), ranked by it and then by id; the counts are of the
  claims the member sees, and `open_questions` is `nil` for a tag group. Read-only, no events, no
  usage record.
  """
  alias Tejente.Knowledge.Search.Application.AreaView
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @max 10

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> top(d, actor_id, cmd) end)

  defp top(d, actor_id, cmd) do
    limit = limit!(cmd[:limit] || @max)
    view = AreaView.open!(d, actor_id, cmd.area)
    {areas, tag} = AreaView.members_of(view, cmd[:group])
    members = d.claims.members(d.scope, areas, tag, AreaView.states())
    members = Enum.filter(members, AreaView.sees(d, view.actor, members))
    dependents = dependents(d, view.actor, Enum.map(members, & &1.id))

    ids =
      members
      |> Enum.sort_by(&{-Map.get(dependents, &1.id, 0), &1.id})
      |> Enum.take(limit)
      |> Enum.map(& &1.id)

    %{
      claims:
        for claim <- d.claims.get_many(d.scope, ids) do
          claim |> AreaView.strip() |> Map.put(:dependents, Map.get(dependents, claim.id, 0))
        end,
      total: length(members),
      suspect: Enum.count(members, &(&1.state == :suspect)),
      open_questions: questions(d, cmd[:group], areas)
    }
  end

  defp limit!(n) when is_integer(n) and n in 1..@max, do: n
  defp limit!(_), do: Context.fail!(:invalid_input, "limit must be between 1 and #{@max}")

  defp questions(_d, {kind, _}, _areas) when kind in [:tag, :untagged], do: nil
  defp questions(d, _group, areas), do: AreaView.open_questions(d, areas)

  defp dependents(d, actor, ids) do
    degrees = d.graph.in_degrees(d.scope, ids)
    seen? = AreaView.sees(d, actor, degrees |> Map.values() |> Enum.concat())

    Map.new(degrees, fn {node, groups} ->
      {node, groups |> Enum.filter(seen?) |> Enum.sum_by(& &1.count)}
    end)
  end
end
