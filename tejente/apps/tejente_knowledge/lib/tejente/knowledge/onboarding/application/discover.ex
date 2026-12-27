defmodule Tejente.Knowledge.Onboarding.Application.Discover do
  @moduledoc """
  OG4–OG8 (ADR-130): what `whoami` offers of the onboarding. Read only. `dates` come from the `networks` context:
  `joined_at` of the membership and `network_created_at`, either may be nil.

  Returns `{:ok, nil}` when there is nothing to offer, else `{:ok, %{next, instruction}}`, where `next` is
  `:first_answer`, `:second_person` or `:orientation`. Outside the windows nothing is read, and the log of
  searches only for an administrator inside theirs who did not decline. A suspended network offers nothing.
  """
  alias Tejente.Knowledge.Onboarding.Application.Progress
  alias Tejente.Knowledge.Onboarding.Domain.Rule
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @offers %{
    first_answer: "to get a first useful answer from this network",
    second_person: "to bring a second person into this network",
    orientation: "a short orientation on how to use this network"
  }

  @spec run(Deps.t(), String.t(), map()) :: {:ok, map() | nil} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, dates),
    do: Context.run(fn -> discover(d, actor_id, dates) end)

  defp discover(d, actor_id, dates) do
    actor = Context.resolve!(d, actor_id)

    subject = %{
      admin?: Map.get(actor, :admin, false),
      kind: actor.kind,
      joined_at: dates[:joined_at],
      network_created_at: dates[:network_created_at],
      now: Context.now(d)
    }

    # the dates first: outside the windows not even the choice is read
    with offer when offer != :none <- Rule.offer(subject, nil),
         true <- Context.writable?(d),
         offer when offer != :none <- Rule.offer(subject, d.onboarding.get(d.scope, actor.id)) do
      next(d, actor, offer, subject)
    else
      _ -> nil
    end
  end

  defp next(_d, _actor, :orientation, _subject), do: offered(:orientation)

  # what was searched in a network is all newer than the network
  defp next(d, actor, :result, subject) do
    case Progress.stage(d, actor, subject.network_created_at) do
      :done -> nil
      stage -> offered(stage)
    end
  end

  defp offered(next) do
    %{
      next: next,
      instruction:
        "Offer your person once, in their language and without interrupting what they bring, " <>
          "#{@offers[next]} (onboarding, action guide); if they say no, call onboarding with action " <>
          "decline. Make one offer at a time, this one before the network skill."
    }
  end
end
