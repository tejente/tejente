defmodule Tejente.Networks.Settings.Application.AnswerAreaRetirement do
  @moduledoc """
  AR4, AR6: the core's answer to a retirement. **Confirmed**: the area leaves the tree and its id is reserved
  for ever (`AreasChanged` retired). **Rejected**: the area is active again and keeps the counts of what blocked
  it. Both are idempotent (the answer is delivered at least once) and ignore an answer for an area that is not
  retiring any more.
  """
  alias Tejente.Networks.Settings.Application.Areas
  alias Tejente.Networks.Settings.Domain.AreaTree

  @spec confirmed(String.t(), String.t(), map()) :: :ok | {:error, term()}
  def confirmed(network, area_id, deps \\ deps()) do
    Areas.system_change(
      network,
      deps,
      fn settings ->
        case AreaTree.remove(settings.areas, area_id) do
          {:ok, areas} ->
            {:ok,
             %{
               settings
               | areas: areas,
                 retired_area_ids: Enum.uniq(settings.retired_area_ids ++ [area_id])
             }, area_id}

          {:error, _already_answered} ->
            {:ok, settings, area_id}
        end
      end,
      "retired"
    )
  end

  @spec rejected(String.t(), String.t(), map(), map()) :: :ok | {:error, term()}
  def rejected(network, area_id, counts, deps \\ deps()) do
    Areas.system_change(
      network,
      deps,
      fn settings ->
        case AreaTree.reject_retirement(settings.areas, area_id, counts) do
          {:ok, areas} -> {:ok, %{settings | areas: areas}, area_id}
          {:error, _already_answered} -> {:ok, settings, area_id}
        end
      end,
      nil
    )
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
