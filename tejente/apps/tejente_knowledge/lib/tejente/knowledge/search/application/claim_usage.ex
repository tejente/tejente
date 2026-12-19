defmodule Tejente.Knowledge.Search.Application.ClaimUsage do
  @moduledoc """
  claim_usage (web only, VF1): how much the network used one claim in the last year. `answered` counts
  the answered questions it was part of; `mine` are the actor's own, newest first. The text of other
  people's questions never leaves this use case. Read-only, no events.

  `cmd`: `id`. Returns `{:ok, %{answered, mine: [%{at, question}]}}`; a claim the actor cannot see does
  not exist (`:not_found`).
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @year_seconds 365 * 86_400
  @shown 3

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, %{id: id}, _opts \\ %{}),
    do: Context.run(fn -> usage(d, actor_id, id) end)

  defp usage(d, actor_id, id) do
    actor = Context.resolve!(d, actor_id)
    claim = d.claims.get(d.scope, id)

    if !claim or !Context.can_see?(d, actor, claim),
      do: Context.fail!(:not_found, "Claim #{id} not found")

    since = DateTime.add(Context.now(d), -@year_seconds, :second)

    answered =
      d.usage.list(d.scope, %{claim: id, from: since})
      |> Enum.filter(&(&1[:answered] && &1[:kind] != :audit))

    mine =
      answered
      |> Enum.filter(&(&1.actor == actor.id))
      |> Enum.sort_by(& &1.at, {:desc, DateTime})
      |> Enum.take(@shown)
      |> Enum.map(&Map.take(&1, [:at, :question]))

    %{answered: length(answered), mine: mine}
  end
end
