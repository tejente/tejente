defmodule Tejente.Knowledge.Subscriptions.Application.ListSubscriptions do
  @moduledoc """
  list_subscriptions (ADR-042): what the actor follows, so a lost subscription id
  can be recovered and cancelled. Read-only, no events.

  Returns `{:ok, %{subscriptions: [%{id, target, events, until}]}}`, oldest first,
  only the actor's own and not past their end (the purge may not have run yet).
  `target` is `%{claim: id}`, `%{area: id, tag: tag}` or `%{query: text,
  areas: [id]}`; the vector and model kept to match a question stay inside. Or
  `{:error, %DomainError{}}` for an unknown actor.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, _cmd \\ %{}, _opts \\ %{}),
    do: Context.run(fn -> list_subscriptions(d, actor_id) end)

  defp list_subscriptions(d, actor_id) do
    actor = Context.resolve!(d, actor_id)
    now = Context.now(d)

    mine =
      for s <- d.subscriptions.for_recipient(d.scope, actor.id),
          DateTime.compare(s.until, now) == :gt,
          do: item(s)

    %{subscriptions: mine}
  end

  defp item(s),
    do: %{
      id: s.id,
      target: Map.drop(s.target, [:vector, :model]),
      events: s.events,
      until: s.until
    }
end
