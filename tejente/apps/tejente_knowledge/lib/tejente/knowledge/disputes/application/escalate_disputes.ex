defmodule Tejente.Knowledge.Disputes.Application.EscalateDisputes do
  @moduledoc """
  escalate_disputes: background process (ADR-010). Moves every overdue open dispute one step up the chain
  claim owner → area steward → area owner (repeated roles skipped); past the top it only reminds. Escalation
  never decides.

  Safe to re-run: each dispute is re-checked inside its own transaction.
  Returns `{:ok, %{escalated: [%{dispute, level, to}]}}`.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.{IsoDuration, WritePolicy}

  @spec run(Deps.t(), map()) :: {:ok, %{escalated: [map()]}}
  def run(%Deps{} = d, _opts \\ %{}), do: Context.run(fn -> escalate(d) end)

  @doc "Escalation chain: claim owner → area steward → area owner. Repeated roles are skipped."
  def escalation_chain(claim, area),
    do: [claim.owner, area.steward, area.owner] |> Enum.reject(&is_nil/1) |> Enum.uniq()

  defp escalate(d) do
    now = Context.now(d)
    {d, overdue} = Deps.deciding(d, & &1.disputes.list_due(&1.scope, now))
    ctx = Context.new(d, Context.scheduler())

    escalated =
      for due <- overdue,
          step = escalate_one(d, ctx, due, now),
          do: step

    %{escalated: escalated}
  end

  defp escalate_one(d, ctx, due, now) do
    claim = Context.must_claim(d, due.claim)
    area = Context.must_area(d, claim.area)

    d.uow.in_area(d.scope, area.id, fn tx ->
      dsp = d.disputes.get(tx, due.id)

      # resolved or escalated meanwhile
      if dsp && dsp.open && DateTime.compare(dsp.escalates_at, now) != :gt,
        do: step(d, ctx, tx, dsp, area, now)
    end)
  end

  defp step(d, ctx, tx, dsp, area, now) do
    chain = escalation_chain(Context.must_claim(d, dsp.claim, tx), area)
    level = dsp.escalation_level + 1
    to = Enum.at(chain, min(level, length(chain) - 1))

    escalates_at =
      IsoDuration.add(
        now,
        IsoDuration.new!(WritePolicy.escalation_deadline(area.policy))
      )

    :ok = d.disputes.save(tx, %{dsp | escalation_level: level, escalates_at: escalates_at})

    ev =
      Context.emit(ctx, tx, "DisputeEscalated", "dispute:#{dsp.id}", area.id, %{
        level: level,
        to: to,
        escalates_at: escalates_at
      })

    reminder = if level >= length(chain), do: " (reminder)", else: ""

    Context.notify(
      ctx,
      tx,
      to,
      ev,
      "Dispute #{dsp.id} about #{dsp.claim} is unresolved since its deadline#{reminder}. Please decide by #{Context.day(escalates_at, "?")}."
    )

    for r <- dsp.reporters,
        do: Context.notify(ctx, tx, r, ev, "Your dispute #{dsp.id} was escalated to #{to}.")

    %{dispute: dsp.id, level: level, to: to}
  end
end
