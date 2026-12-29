defmodule Tejente.Knowledge.Subscriptions.Application.DeliverNotices do
  @moduledoc """
  deliver_notices: background process (ADR-009). Reads pending notices, groups them into one digest per
  recipient and delivers them. Delivery is at-least-once: a failed digest stays pending.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}

  @spec run(Deps.t(), map()) :: {:ok, %{delivered: non_neg_integer(), failed: non_neg_integer()}}
  def run(%Deps{} = d, opts \\ %{}) do
    pending = d.outbox.pending(d.scope, opts[:batch] || 500)
    recipients = pending |> Enum.map(& &1.recipient) |> Enum.uniq()
    # a notice dropped for not being seen is gone: decided with the configuration of now (PF13)
    d = if pending == [], do: d, else: Deps.current(d)

    result =
      Enum.reduce(recipients, %{delivered: 0, failed: 0}, fn recipient, acc ->
        all = Enum.filter(pending, &(&1.recipient == recipient))
        # Permissions may have changed since the notice was enqueued (ADR-012).
        stale = not_visible_anymore(d, recipient, all)
        stale_ids = Enum.map(stale, & &1.id)
        if stale_ids != [], do: :ok = d.outbox.mark_delivered(d.scope, stale_ids)
        deliver(d, recipient, all -- stale, acc)
      end)

    {:ok, result}
  end

  defp deliver(_d, _recipient, [], acc), do: acc

  defp deliver(d, recipient, items, acc) do
    notice = %{
      subject: "#{length(items)} update(s) in the Tejente network",
      items: Enum.map(items, &%{event: &1.event, summary: &1.summary})
    }

    case d.notifier.deliver(d.scope, recipient, notice) do
      :ok ->
        ids = Enum.map(items, & &1.id)
        :ok = d.outbox.mark_delivered(d.scope, ids)
        %{acc | delivered: acc.delivered + length(items)}

      {:error, _} ->
        # stays pending; retried on the next run
        %{acc | failed: acc.failed + length(items)}
    end
  end

  # Items about a claim that a person or agent (not a role) can no longer see.
  defp not_visible_anymore(_d, "role:" <> _, _items), do: []

  defp not_visible_anymore(d, recipient, items) do
    actor = Context.resolve(d, recipient)

    Enum.filter(items, fn item ->
      claim = item.about && d.claims.get(d.scope, item.about)
      item.about != nil and (!actor or !claim or !Context.can_see?(d, actor, claim))
    end)
  end
end
