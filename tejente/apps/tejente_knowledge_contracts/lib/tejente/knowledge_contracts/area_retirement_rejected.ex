defmodule Tejente.KnowledgeContracts.AreaRetirementRejected do
  @moduledoc """
  Published by the core when an area being retired still has content (AR6): `networks` reopens it and keeps the
  counts to show. Counts only (`claims`, `proposals`, `gaps`, `disputes`, `imports`, and `documents`
  and `submissions`, which a payload of before does not carry), never what the content says.
  """
  use Tejente.Shared.DomainEvent

  @keys ~w(claims proposals gaps disputes imports)
  # added later: absent in the events already stored
  @optional ~w(documents submissions)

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
      "counts" =>
        Map.merge(Map.new(@keys, &{&1, Map.get(e.counts, &1, 0)}), Map.take(e.counts, @optional))
    }

  @impl true
  def from_map(%{"network_id" => n, "area_id" => a, "counts" => %{} = counts})
      when is_binary(n) and is_binary(a) do
    taken = Map.take(counts, @keys ++ @optional)

    if Enum.all?(@keys, &is_integer(counts[&1])) and Enum.all?(Map.values(taken), &is_integer/1),
      do: {:ok, %__MODULE__{network_id: n, area_id: a, counts: taken}},
      else: {:error, {:invalid_payload, __MODULE__, counts}}
  end

  def from_map(map), do: {:error, {:invalid_payload, __MODULE__, map}}
end
