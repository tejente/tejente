defmodule Tejente.Knowledge.Shared.Application.AreaUsage do
  @moduledoc """
  area_usage (AR4, AR6): what an area holds, for the network admin's retirement. Counts claims in **every**
  state (archived and rejected ones too: they are history), proposals among them, open gaps (open, predicted or
  with a proposal on the way), open disputes, import jobs still running and documents in custody. It counts regardless of who may see
  what and never names content. An area is `empty?` when every count is zero.

  Returns `%{claims, proposals, gaps, disputes, imports, documents, empty?}`.
  """
  alias Tejente.Knowledge.Shared.Application.Deps

  # Later than any deadline: `list_due` then returns every open dispute.
  @forever ~U[9999-12-31 00:00:00Z]

  @spec run(Deps.t(), String.t()) :: map()
  def run(%Deps{} = d, area) do
    claims = d.claims.list(d.scope, %{area: area})
    claim_area = Map.new(claims, &{&1.id, &1.area})

    counts = %{
      claims: length(claims),
      proposals: Enum.count(claims, &(&1.state == :proposed)),
      gaps: length(d.gaps.list(d.scope, %{area: area, states: [:open, :predicted, :proposed]})),
      disputes:
        Enum.count(d.disputes.list_due(d.scope, @forever), &(claim_area[&1.claim] == area)),
      imports: Enum.count(d.imports.runnable(d.scope), &(&1.area == area)),
      documents: Enum.count(d.documents.list(d.scope, %{area: area}), &(&1.status == :active))
    }

    Map.put(
      counts,
      :empty?,
      Enum.all?([:claims, :gaps, :disputes, :imports, :documents], &(counts[&1] == 0))
    )
  end
end
