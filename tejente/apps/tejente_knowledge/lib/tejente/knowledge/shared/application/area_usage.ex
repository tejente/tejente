defmodule Tejente.Knowledge.Shared.Application.AreaUsage do
  @moduledoc """
  area_usage (AR4, AR6): what an area holds, for the network admin's retirement. Counts claims in **every**
  state (archived and rejected ones too: they are history), proposals among them, open gaps (open, predicted or
  with a proposal on the way), open disputes, import jobs still running and documents in custody. It counts regardless of who may see
  what and never names content. An area is `empty?` when every count is zero.

  Returns `%{claims, proposals, gaps, disputes, imports, documents, empty?}`.
  """
  alias Tejente.Knowledge.Claims.Domain.Claim
  alias Tejente.Knowledge.Shared.Application.Deps

  @spec run(Deps.t(), String.t()) :: map()
  def run(%Deps{} = d, area) do
    claims =
      for %{area: ^area} = group <- d.claims.count_by_area(d.scope, Claim.states()), do: group

    gaps = d.gaps.count_by_area(d.scope, [area], [:open, :predicted, :proposed])

    counts = %{
      claims: Enum.sum_by(claims, & &1.count),
      proposals: Enum.sum_by(Enum.filter(claims, &(&1.state == :proposed)), & &1.count),
      gaps: Enum.sum_by(gaps, & &1.count),
      disputes: d.disputes.count_open_in(d.scope, area),
      imports: Enum.count(d.imports.runnable(d.scope), &(&1.area == area)),
      documents: d.documents.count_active(d.scope, area),
      submissions: d.forms.count_held(d.scope, area)
    }

    Map.put(
      counts,
      :empty?,
      Enum.all?(
        [:claims, :gaps, :disputes, :imports, :documents, :submissions],
        &(counts[&1] == 0)
      )
    )
  end
end
