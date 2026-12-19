defmodule Tejente.Networks.Networks.Domain.Network do
  @moduledoc """
  One tenant: an independent Tejente network (ADR-031). State machine only:
  `active` ⇄ `suspended`, both → `deleted` (final). Repeating a transition is a
  no-op without events.
  """
  alias Tejente.Networks.Networks.Domain.NetworkId

  alias Tejente.NetworksContracts.{
    NetworkCreated,
    NetworkDeleted,
    NetworkRenamed,
    NetworkResumed,
    NetworkSuspended
  }

  @enforce_keys [:id, :name, :status]
  defstruct [:id, :name, :status]

  @type status :: :active | :suspended | :deleted
  @type t :: %__MODULE__{id: NetworkId.t(), name: String.t(), status: status()}
  @type result :: {:ok, {t(), [struct()]}} | {:error, {:network_deleted, String.t()}}

  @spec create(NetworkId.t(), String.t()) :: {t(), [NetworkCreated.t()]}
  def create(%NetworkId{} = id, name) when is_binary(name) do
    {%__MODULE__{id: id, name: name, status: :active},
     [%NetworkCreated{network_id: id.value, name: name}]}
  end

  @spec suspend(t()) :: result()
  def suspend(%__MODULE__{status: :suspended} = n), do: {:ok, {n, []}}

  def suspend(%__MODULE__{status: :active} = n),
    do: {:ok, {%{n | status: :suspended}, [%NetworkSuspended{network_id: n.id.value}]}}

  def suspend(%__MODULE__{} = n), do: deleted(n)

  @spec resume(t()) :: result()
  def resume(%__MODULE__{status: :active} = n), do: {:ok, {n, []}}

  def resume(%__MODULE__{status: :suspended} = n),
    do: {:ok, {%{n | status: :active}, [%NetworkResumed{network_id: n.id.value}]}}

  def resume(%__MODULE__{} = n), do: deleted(n)

  @spec delete(t()) :: result()
  def delete(%__MODULE__{status: :deleted} = n), do: {:ok, {n, []}}

  def delete(%__MODULE__{} = n),
    do: {:ok, {%{n | status: :deleted}, [%NetworkDeleted{network_id: n.id.value}]}}

  @doc "The admin gives the network another name; the id never changes (NS1). Same name: no event."
  @spec rename(t(), String.t()) :: result()
  def rename(%__MODULE__{status: :deleted} = n, _name), do: deleted(n)
  def rename(%__MODULE__{name: name} = n, name), do: {:ok, {n, []}}

  def rename(%__MODULE__{} = n, name) when is_binary(name),
    do: {:ok, {%{n | name: name}, [%NetworkRenamed{network_id: n.id.value}]}}

  @doc "Writes are accepted only while active (TN5)."
  @spec writable?(t()) :: boolean()
  def writable?(%__MODULE__{status: status}), do: status == :active

  @doc "Reads are allowed while active or suspended (TN5)."
  @spec readable?(t()) :: boolean()
  def readable?(%__MODULE__{status: status}), do: status in [:active, :suspended]

  @spec restore(map()) :: t()
  def restore(%{id: id, name: name, status: status})
      when status in ["active", "suspended", "deleted"],
      do: %__MODULE__{id: NetworkId.new!(id), name: name, status: String.to_existing_atom(status)}

  @spec to_primitives(t()) :: map()
  def to_primitives(%__MODULE__{} = n),
    do: %{id: n.id.value, name: n.name, status: Atom.to_string(n.status)}

  defp deleted(n), do: {:error, {:network_deleted, n.id.value}}
end
