defmodule Tejente.KnowledgeContracts.AreaRetirementRejected do
  @moduledoc """
  Published by the core when an area being retired still has content (AR6): `networks` reopens it and keeps the
  counts to show. Counts only (`claims`, `proposals`, `gaps`, `disputes`, `imports`), never what the content says.
  """
  use Tejente.Shared.DomainEvent

  @keys ~w(claims proposals gaps disputes imports)

  @enforce_keys [:network_id, :area_id, :counts]
  defstruct [:network_id, :area_id, :counts]

  @impl true
  def name, do: "knowledge.area_retirement.rejected.v1"

  @impl true
  def aggregate_id(%__MODULE__{network_id: id}), do: id

  @impl true
  def to_map(%__MODULE__{} = e),
    do: %{
      "network_id" => e.network_id,
      "area_id" => e.area_id,
      "counts" => Map.new(@keys, &{&1, Map.get(e.counts, &1, 0)})
    }

  @impl true
  def from_map(%{"network_id" => n, "area_id" => a, "counts" => %{} = counts})
      when is_binary(n) and is_binary(a) do
    if Enum.all?(@keys, &is_integer(counts[&1])),
      do: {:ok, %__MODULE__{network_id: n, area_id: a, counts: Map.take(counts, @keys)}},
      else: {:error, {:invalid_payload, __MODULE__, counts}}
  end

  def from_map(map), do: {:error, {:invalid_payload, __MODULE__, map}}
end
