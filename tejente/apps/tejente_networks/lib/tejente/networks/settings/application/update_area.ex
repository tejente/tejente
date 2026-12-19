defmodule Tejente.Networks.Settings.Application.UpdateArea do
  @moduledoc """
  AR2, AR3: a network admin changes the owner, steward or policy of an area. The id, parent and status never
  change here. The new policy rules from now on: nothing already published is touched; the change is recorded
  in the area's history by the core (it listens to `AreasChanged`).

  `input`: `actor`, `network`, `area_id`, `changes` (`owner`, `steward`, `policy`), optional `version`.
  """
  alias Tejente.Networks.Settings.Application.Areas
  alias Tejente.Networks.Settings.Domain.AreaTree

  @spec run(map(), map()) :: {:ok, map()} | {:error, term()}
  def run(input, deps \\ deps()) do
    Areas.change(
      input,
      deps,
      fn settings ->
        with {:ok, areas} <- AreaTree.update(settings.areas, input[:area_id], input[:changes]),
             do: {:ok, areas, input[:area_id]}
      end,
      "updated"
    )
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
