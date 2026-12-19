defmodule Tejente.Knowledge.Handoffs.Application.Reply do
  @moduledoc "HO5: adds to the thread. `cmd`: `request_id`, `handoff_id`, `text`."
  alias Tejente.Knowledge.Handoffs.Application.Support
  alias Tejente.Knowledge.Handoffs.Domain.Handoff
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, opts \\ %{}),
    do: Context.run(fn -> once(d, actor_id, cmd, opts) end)

  defp once(d, actor_id, cmd, opts) do
    idempotency = Context.idempotency_key("handoff_reply", cmd.request_id)

    case d.idempotency.get(d.scope, idempotency) do
      nil -> reply(d, actor_id, cmd, opts, idempotency)
      previous -> previous
    end
  end

  defp reply(d, actor_id, cmd, opts, idempotency) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    text = Support.text!(cmd[:text])
    :ok = Support.within_limit!(d, actor)
    first = Support.mine!(d, actor, cmd.handoff_id, d.scope)
    :ok = Support.current!(first)
    :ok = Support.answerable!(first)
    area = first.area
    ctx = Context.new(d, actor)
    key = Support.key(opts)

    d.uow.in_area(d.scope, area, fn tx ->
      handoff = Support.mine!(d, actor, cmd.handoff_id, tx)
      :ok = Support.current!(handoff)
      from_sender? = from_sender?(handoff, actor)

      updated =
        Handoff.add_message(handoff, Support.message(d, actor, key, text, from_sender?))

      :ok = d.handoffs.save(tx, updated)

      other = if from_sender?, do: handoff.to, else: handoff.sender
      event = Context.emit(ctx, tx, "HandoffReplied", "handoff:#{handoff.id}", area, %{to: other})
      Context.notify(ctx, tx, other, event, "HandoffReplied: #{handoff.id} in #{area}")

      result = %{handoff_id: handoff.id, messages: length(updated.messages)}
      :ok = d.idempotency.save(tx, idempotency, result)
      result
    end)
  end

  # Within one person both sides are the same actor: the turn alternates.
  defp from_sender?(%{sender: sender, to: to} = handoff, %{id: id})
       when sender == id and to == id,
       do: not List.last(handoff.messages).from_sender?

  defp from_sender?(handoff, actor), do: handoff.sender == actor.id
end
