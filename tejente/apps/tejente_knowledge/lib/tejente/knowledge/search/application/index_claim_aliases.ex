defmodule Tejente.Knowledge.Search.Application.IndexClaimAliases do
  @moduledoc """
  index_claim_aliases, the periodic sweep of ADR-039: index the phrasings of the active
  claims that are missing them (a claim approved outside ingest, or one whose aliases could
  not be generated when it was published). Idempotent: the use case skips the claim when its
  aliases already match its version.

  It never fails a tick: each claim runs on its own and a failing claim is counted, not raised.
  """
  alias Tejente.Knowledge.Search.Application.IndexAliases
  alias Tejente.Knowledge.Shared.Application.Deps

  @default_batch 25

  @spec run(Deps.t()) :: {:ok, map()}
  def run(%Deps{} = d) do
    if d.config[:index_aliases] do
      batch = d.config[:alias_batch] || @default_batch
      claims = d.claims.list(d.scope, %{states: [:active]}) |> pick(batch)
      results = Enum.map(claims, &index_one(d, &1.id))
      {:ok, summarize(results)}
    else
      {:ok, %{checked: 0, indexed: 0, skipped: 0, failed: 0}}
    end
  end

  # A failing claim is counted, not raised: the tick must survive a provider error.
  defp index_one(d, id) do
    IndexAliases.run(d, id)
  rescue
    e -> {:error, e}
  end

  # At most `batch` per tick: each claim may cost a model call, and a tick is killed at 120 s.
  # Over that, a sample spreads the work across ticks; a script does the full backfill.
  defp pick(claims, batch) when length(claims) <= batch, do: claims
  defp pick(claims, batch), do: claims |> Enum.shuffle() |> Enum.take(batch)

  defp summarize(results) do
    Enum.reduce(results, %{checked: length(results), indexed: 0, skipped: 0, failed: 0}, fn
      {:ok, %{indexed: n, skipped: _}}, acc ->
        %{acc | indexed: acc.indexed + n, skipped: acc.skipped + 1}

      {:ok, %{indexed: n}}, acc ->
        %{acc | indexed: acc.indexed + n}

      {:error, _}, acc ->
        %{acc | failed: acc.failed + 1}
    end)
  end
end
