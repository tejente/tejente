defmodule Tejente.Knowledge.Onboarding.Application.Progress do
  @moduledoc false
  # OG3, OG7: worked out from the log of searches at each call. Only answers that a claim the caller reads now
  # gave count, so what they cannot read changes nothing (ADR-071).
  alias Tejente.Knowledge.Onboarding.Domain.Rule
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}

  @doc "Where the network is for `actor`; `since` narrows the log read to what can matter (nil: all of it)."
  def stage(%Deps{} = d, actor, since) do
    answered = d.usage.answerers(d.scope, since, d.config.answer_threshold)

    readable =
      d.claims.get_many(d.scope, Enum.map(answered, &elem(&1, 0)))
      |> Enum.filter(&Context.can_see?(d, actor, &1))
      |> MapSet.new(& &1.id)

    answered
    |> Enum.filter(fn {claim, _people} -> claim in readable end)
    |> Enum.flat_map(&elem(&1, 1))
    |> Enum.uniq()
    |> length()
    |> Rule.stage()
  end
end
