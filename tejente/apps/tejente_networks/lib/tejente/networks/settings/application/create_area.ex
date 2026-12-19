defmodule Tejente.Networks.Settings.Application.CreateArea do
  @moduledoc """
  AR2: a network admin creates an area or a sub-area. `AreaTree` decides who may exist (slug id, not
  retired, parent present and not retiring, depth), the core's parser validates the whole configuration,
  and the write is refused if the settings changed since the screen read them (`version`).

  `input`: `actor`, `network`, `area` (`id`, `parent`, `owner`, `steward`, `policy` as in `network.json`),
  optional `version`. Returns `{:ok, %{areas, version, area_id}}`.
  """
  alias Tejente.Networks.Settings.Application.Areas
  alias Tejente.Networks.Settings.Domain.AreaTree

  @spec run(map(), map()) :: {:ok, map()} | {:error, term()}
  def run(input, deps \\ deps()) do
    Areas.change(
      input,
      deps,
      fn settings ->
        with {:ok, areas} <-
               AreaTree.create(settings.areas, settings.retired_area_ids, input[:area]),
             do: {:ok, areas, input[:area]["id"]}
      end,
      "created"
    )
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
