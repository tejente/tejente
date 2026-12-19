defmodule Tejente.AccountsContracts.AgentRevokedByAdmin do
  @moduledoc """
  Published when the admin of a network revokes an agent of that network: an API key (`kind` `"api_key"`) or an
  OAuth connection (`kind` `"connection"`). It says who revoked what, and the outbox row says when. Ids only, never
  a secret (AG2, AG3).
  """
  use Tejente.Shared.DomainEvent

  @enforce_keys [:kind, :agent_id, :owner_id, :network_id, :revoked_by]
  defstruct [:kind, :agent_id, :owner_id, :network_id, :revoked_by]

  @impl true
  def name, do: "accounts.agent.revoked_by_admin.v1"

  @impl true
  def aggregate_id(%__MODULE__{agent_id: id}), do: id

  @impl true
  def to_map(%__MODULE__{} = e) do
    %{
      "kind" => e.kind,
      "agent_id" => e.agent_id,
      "owner_id" => e.owner_id,
      "network_id" => e.network_id,
      "revoked_by" => e.revoked_by
    }
  end

  @impl true
  def from_map(%{
        "kind" => kind,
        "agent_id" => agent_id,
        "owner_id" => owner_id,
        "network_id" => network_id,
        "revoked_by" => revoked_by
      }),
      do:
        {:ok,
         %__MODULE__{
           kind: kind,
           agent_id: agent_id,
           owner_id: owner_id,
           network_id: network_id,
           revoked_by: revoked_by
         }}

  def from_map(map), do: {:error, {:invalid_payload, __MODULE__, map}}
end
