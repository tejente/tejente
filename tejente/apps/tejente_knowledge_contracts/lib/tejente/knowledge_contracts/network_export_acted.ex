defmodule Tejente.KnowledgeContracts.NetworkExportActed do
  @moduledoc """
  Published by the core when a whole export of a network is asked for, downloaded or removed (EX13): `networks`
  writes it in the admin log. `action` is `requested`, `downloaded` or `removed`; `by` an actor id or
  `system`; `entry_id` keeps it to one entry. Ids only.
  """
  use Tejente.Shared.DomainEvent

  @enforce_keys [:network_id, :export_id, :action, :by, :at, :entry_id]
  defstruct [:network_id, :export_id, :action, :by, :at, :entry_id]

  @actions ~w(requested downloaded removed)

  @impl true
  def name, do: "knowledge.network_export.acted.v1"

  @impl true
  def aggregate_id(%__MODULE__{network_id: id}), do: id

  @impl true
  def to_map(%__MODULE__{} = e),
    do: %{
      "network_id" => e.network_id,
      "export_id" => e.export_id,
      "action" => e.action,
      "by" => e.by,
      "at" => e.at,
      "entry_id" => e.entry_id
    }

  @impl true
  def from_map(
        %{
          "network_id" => network,
          "export_id" => export,
          "action" => action,
          "by" => by,
          "at" => at,
          "entry_id" => entry
        } = map
      )
      when action in @actions do
    if Enum.all?([network, export, by, at, entry], &is_binary/1),
      do:
        {:ok,
         %__MODULE__{
           network_id: network,
           export_id: export,
           action: action,
           by: by,
           at: at,
           entry_id: entry
         }},
      else: {:error, {:invalid_payload, __MODULE__, map}}
  end

  def from_map(map), do: {:error, {:invalid_payload, __MODULE__, map}}
end
