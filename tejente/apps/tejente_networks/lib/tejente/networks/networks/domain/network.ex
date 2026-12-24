defmodule Tejente.Networks.Networks.Domain.Network do
  @moduledoc """
  One tenant: an independent Tejente network (ADR-031). State machine only:
  `active` ⇄ `suspended`, both → `deleted` (final). Repeating a transition is a
  no-op without events.

  It also keeps when its onboarding ended (ON19), `nil` while it has not. Only
  `NetworkRepository.end_onboarding/2` writes it, so that the first date stays. And whether the instance demands
  that it pays its AI with a key of its own (AIK6), which only `NetworkRepository.require_ai_key/2` writes.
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
  defstruct [:id, :name, :status, :onboarding_ended_at, own_ai_key_required: false]

  @type status :: :active | :suspended | :deleted
  @type t :: %__MODULE__{
          id: NetworkId.t(),
          name: String.t(),
          status: status(),
          onboarding_ended_at: DateTime.t() | nil,
          own_ai_key_required: boolean()
        }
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

  @doc "Whether its administrator is still to go through the onboarding (ON19): never while suspended."
  @spec onboarding_pending?(t()) :: boolean()
  def onboarding_pending?(%__MODULE__{status: :active, onboarding_ended_at: nil}), do: true
  def onboarding_pending?(%__MODULE__{}), do: false

  @spec restore(map()) :: t()
  def restore(%{id: id, name: name, status: status} = primitives)
      when status in ["active", "suspended", "deleted"],
      do: %__MODULE__{
        id: NetworkId.new!(id),
        name: name,
        status: String.to_existing_atom(status),
        onboarding_ended_at: Map.get(primitives, :onboarding_ended_at),
        own_ai_key_required: Map.get(primitives, :own_ai_key_required, false)
      }

  @spec to_primitives(t()) :: map()
  def to_primitives(%__MODULE__{} = n),
    do:
      Map.merge(
        summary(n),
        Map.take(n, [:onboarding_ended_at, :own_ai_key_required])
      )

  @doc "What the use cases answer about a network."
  @spec summary(t()) :: %{id: String.t(), name: String.t(), status: String.t()}
  def summary(%__MODULE__{} = n),
    do: %{id: n.id.value, name: n.name, status: Atom.to_string(n.status)}

  defp deleted(n), do: {:error, {:network_deleted, n.id.value}}
end
