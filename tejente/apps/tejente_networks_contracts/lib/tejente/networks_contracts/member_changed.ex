defmodule Tejente.NetworksContracts.MemberChanged do
  @moduledoc """
  Published when a network admin changes a member (MB2): their kind, roles or admin flag. The other
  admin screens refresh with it and a role change is as auditable as a removal. It carries domain
  roles (never e-mails or tokens) so the event says what changed without a second read.
  """
  use Tejente.Shared.DomainEvent

  @kinds ~w(person agent)

  @enforce_keys [:network_id, :actor_id, :kind]
  defstruct [:network_id, :actor_id, :kind, roles: [], admin: false]

  @impl true
  def name, do: "networks.member.changed.v1"

  @impl true
  def aggregate_id(%__MODULE__{network_id: id}), do: id

  @impl true
  def to_map(%__MODULE__{} = e),
    do: %{
      "network_id" => e.network_id,
      "actor_id" => e.actor_id,
      "kind" => e.kind,
      "roles" => e.roles,
      "admin" => e.admin
    }

  @impl true
  def from_map(%{} = map) do
    with %{
           "network_id" => n,
           "actor_id" => a,
           "kind" => kind,
           "roles" => roles,
           "admin" => admin
         }
         when is_binary(n) and is_binary(a) and kind in @kinds and is_list(roles) and
                is_boolean(admin) <- map,
         true <- Enum.all?(roles, &is_binary/1) do
      {:ok, %__MODULE__{network_id: n, actor_id: a, kind: kind, roles: roles, admin: admin}}
    else
      _ -> {:error, {:invalid_payload, __MODULE__, map}}
    end
  end

  def from_map(map), do: {:error, {:invalid_payload, __MODULE__, map}}
end
