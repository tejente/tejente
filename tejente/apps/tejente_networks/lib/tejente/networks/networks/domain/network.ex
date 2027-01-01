defmodule Tejente.Networks.Networks.Domain.Network do
  @moduledoc """
  One tenant: an independent Tejente network (ADR-031). State machine only:
  `active` ⇄ `suspended`, both → `deleted` (final). Repeating a transition is a
  no-op without events.

  It also keeps when its onboarding ended (ON19), `nil` while it has not. Only
  `NetworkRepository.end_onboarding/2` writes it, so that the first date stays. And whether the instance demands
  that it pays its AI with a key of its own (AIK6), which only `NetworkRepository.require_ai_key/2` writes.

  `origin` says whether the instance created it or somebody who registered (OR3), and then `opened_by` is their
  account; both are written once.
  """
  alias Tejente.Networks.Networks.Domain.NetworkId

  alias Tejente.NetworksContracts.{
    NetworkCreated,
    NetworkDeleted,
    NetworkExpired,
    NetworkRenamed,
    NetworkResumed,
    NetworkSuspended
  }

  @enforce_keys [:id, :name, :status]
  defstruct [
    :id,
    :name,
    :status,
    :onboarding_ended_at,
    :opened_by,
    origin: :instance,
    own_ai_key_required: false
  ]

  @type status :: :active | :suspended | :deleted
  @type t :: %__MODULE__{
          id: NetworkId.t(),
          name: String.t(),
          status: status(),
          onboarding_ended_at: DateTime.t() | nil,
          own_ai_key_required: boolean(),
          origin: :instance | :open,
          opened_by: String.t() | nil
        }
  @type result :: {:ok, {t(), [struct()]}} | {:error, {:network_deleted, String.t()}}

  @doc "The name of a network as it is stored: trimmed, and not blank."
  @spec name(term()) :: {:ok, String.t()} | {:error, {:invalid, module(), :name}}
  def name(value) when is_binary(value) do
    case String.trim(value) do
      "" -> {:error, {:invalid, __MODULE__, :name}}
      trimmed -> {:ok, trimmed}
    end
  end

  def name(_value), do: {:error, {:invalid, __MODULE__, :name}}

  @spec create(NetworkId.t(), String.t()) :: {t(), [NetworkCreated.t()]}
  def create(%NetworkId{} = id, name) when is_binary(name) do
    {%__MODULE__{id: id, name: name, status: :active},
     [%NetworkCreated{network_id: id.value, name: name}]}
  end

  @doc "OR3: as `create/2`, by whoever registers with the account `user_id`."
  @spec open(NetworkId.t(), String.t(), String.t()) :: {t(), [NetworkCreated.t()]}
  def open(%NetworkId{} = id, name, user_id) when is_binary(user_id) do
    {network, events} = create(id, name)
    {%{network | origin: :open, opened_by: user_id}, events}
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

  @doc "OR14: as `delete/1`, because its date came. Only one of open origin."
  @spec expire(t()) :: result()
  def expire(%__MODULE__{origin: :open} = n) do
    with {:ok, {deleted, [_ | _] = events}} <- delete(n),
         do:
           {:ok,
            {deleted, events ++ [%NetworkExpired{network_id: n.id.value, opened_by: n.opened_by}]}}
  end

  @doc "The admin gives the network another name; the id never changes (NS1). Same name: no event."
  @spec rename(t(), String.t()) :: result()
  def rename(%__MODULE__{status: :deleted} = n, _name), do: deleted(n)
  def rename(%__MODULE__{name: name} = n, name), do: {:ok, {n, []}}

  def rename(%__MODULE__{} = n, name) when is_binary(name),
    do: {:ok, {%{n | name: name}, [%NetworkRenamed{network_id: n.id.value}]}}

  @doc """
  AIK6, AIK7: whether the network is never paid by the instance for want of a key of its own: the instance demands
  one, or it was born from open registration, whose demand is not changed. A credit is looked at before this.
  """
  @spec own_ai_key_required?(t()) :: boolean()
  def own_ai_key_required?(%__MODULE__{own_ai_key_required: required, origin: origin}),
    do: required or origin == :open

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
        own_ai_key_required: Map.get(primitives, :own_ai_key_required, false),
        origin: origin(Map.get(primitives, :origin)),
        opened_by: Map.get(primitives, :opened_by)
      }

  @spec to_primitives(t()) :: map()
  def to_primitives(%__MODULE__{} = n),
    do:
      Map.merge(
        summary(n),
        n
        |> Map.take([:onboarding_ended_at, :own_ai_key_required, :opened_by])
        |> Map.put(:origin, Atom.to_string(n.origin))
      )

  defp origin("open"), do: :open
  defp origin(_instance), do: :instance

  @doc "What the use cases answer about a network."
  @spec summary(t()) :: %{id: String.t(), name: String.t(), status: String.t()}
  def summary(%__MODULE__{} = n),
    do: %{id: n.id.value, name: n.name, status: Atom.to_string(n.status)}

  defp deleted(n), do: {:error, {:network_deleted, n.id.value}}
end
