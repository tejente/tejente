defmodule Tejente.Knowledge.Claims.Application.ExpireClaims do
  @moduledoc """
  expire_claims: background process (ADR-010).
  Warns owners before expiry (once per `valid_until`) and expires claims whose
  `valid_until` has passed, making their dependents suspect.

  Safe to re-run: every item is re-checked inside its own transaction, so a
  second run changes nothing. Returns `{:ok, %{warned, expired}}` (claim ids).
  """
  alias Tejente.Knowledge.Claims.Domain.Claim
  alias Tejente.Knowledge.Shared.Application.{Cascade, Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.IsoDuration

  @spec run(Deps.t(), map()) :: {:ok, %{warned: [String.t()], expired: [String.t()]}}
  def run(%Deps{} = d, _opts \\ %{}), do: Context.run(fn -> expire_claims(d) end)

  defp expire_claims(d) do
    now = Context.now(d)
    {d, candidates} = Deps.deciding(d, &candidates(&1, now))
    ctx = Context.new(d, Context.scheduler())

    Enum.reduce(candidates, %{warned: [], expired: []}, &handle(d, ctx, now, &1, &2))
  end

  # to expire or to warn: one already warned and not due yet is nothing to do
  defp candidates(d, now) do
    horizon = IsoDuration.add(now, IsoDuration.new!(d.config.expiry_warning))

    d.claims.list(d.scope, %{
      states: [:active, :suspect],
      expiring_before: DateTime.add(horizon, 1, :millisecond)
    })
    |> Enum.filter(&(due?(&1, now) or not warned?(&1)))
  end

  defp handle(d, ctx, now, candidate, acc) do
    if due?(candidate, now),
      do: add_if(acc, :expired, candidate.id, expire(d, ctx, candidate, now)),
      else: add_if(acc, :warned, candidate.id, warn(d, ctx, candidate))
  end

  defp add_if(acc, key, id, true), do: Map.update!(acc, key, &(&1 ++ [id]))
  defp add_if(acc, _key, _id, false), do: acc

  defp due?(c, now), do: c.valid_until != nil and DateTime.compare(c.valid_until, now) != :gt

  defp warned?(%{expiry_warned_for: nil, valid_until: nil}), do: true
  defp warned?(%{expiry_warned_for: nil}), do: false
  defp warned?(%{valid_until: nil}), do: false

  defp warned?(%{expiry_warned_for: warned_for, valid_until: until}),
    do: DateTime.compare(warned_for, until) == :eq

  defp expire(d, ctx, candidate, now) do
    Cascade.with_lock(d, candidate.area, candidate.id, fn tx, locked ->
      claim = Context.must_claim(d, candidate.id, tx)

      # renewed meanwhile
      if claim.state in [:active, :suspect] and due?(claim, now) do
        expired = Context.ok!(Claim.expire(claim))
        :ok = d.claims.save(tx, expired)

        ev =
          Context.emit(ctx, tx, "ClaimExpired", "claim:#{claim.id}", claim.area, %{
            valid_until: claim.valid_until
          })

        Context.notify(
          ctx,
          tx,
          claim.owner,
          ev,
          "#{claim.id} expired on #{Context.day(claim.valid_until, "?")}. Renew or archive it."
        )

        Cascade.mark_dependents_suspect(ctx, tx, expired, locked, :expiry)
        true
      else
        false
      end
    end)
  end

  defp warn(d, ctx, candidate) do
    d.uow.in_area(d.scope, candidate.area, fn tx ->
      claim = Context.must_claim(d, candidate.id, tx)

      if warned?(claim) do
        false
      else
        :ok = d.claims.save(tx, %{claim | expiry_warned_for: claim.valid_until})

        ev =
          Context.emit(ctx, tx, "ClaimExpiryWarned", "claim:#{claim.id}", claim.area, %{
            valid_until: claim.valid_until
          })

        Context.notify(
          ctx,
          tx,
          claim.owner,
          ev,
          "#{claim.id} expires on #{Context.day(claim.valid_until, "?")}. Renew it to keep it active."
        )

        true
      end
    end)
  end
end
