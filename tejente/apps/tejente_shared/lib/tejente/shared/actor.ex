defmodule Tejente.Shared.Actor do
  @moduledoc """
  Who runs a use case. Built at the edge (web session, API key, subscriber) and
  passed in the use case input as `actor`; contexts never ask the identity
  context who someone is.

  - `:user` — a person, `permissions` resolved from their roles.
  - `:agent` — an API key (`id` is the key id) acting `on_behalf_of` its owner in
    `network`, limited to the key's permissions (ADR-034).
  - `:system` — subscribers, seeds and tasks; allowed to do everything.
  - `:anonymous` — nobody is logged in; no permissions.

  `label` is what an agent's key is called, to tell two keys of one person apart. It grants nothing.

  `permissions` is a `MapSet` of strings (`"<ctx>.<aggregate>.<verb>"`) or `:all`.
  """

  @enforce_keys [:kind]
  defstruct [:id, :kind, :on_behalf_of, :network, :label, permissions: MapSet.new()]

  @type kind :: :user | :agent | :system | :anonymous
  @type permissions :: MapSet.t(String.t()) | :all
  @type t :: %__MODULE__{
          id: String.t() | nil,
          kind: kind(),
          on_behalf_of: String.t() | nil,
          network: String.t() | nil,
          label: String.t() | nil,
          permissions: permissions()
        }

  @spec user(String.t(), permissions() | [String.t()]) :: t()
  def user(id, permissions), do: %__MODULE__{id: id, kind: :user, permissions: set(permissions)}

  @spec agent(String.t(), String.t(), permissions() | [String.t()], String.t() | nil) :: t()
  def agent(key_id, owner_id, permissions, network \\ nil),
    do: %__MODULE__{
      id: key_id,
      kind: :agent,
      on_behalf_of: owner_id,
      network: network,
      permissions: set(permissions)
    }

  @spec system() :: t()
  def system, do: %__MODULE__{id: "system", kind: :system, permissions: :all}

  @spec anonymous() :: t()
  def anonymous, do: %__MODULE__{kind: :anonymous}

  @doc "The person accountable for the action: the user, or the owner of an API key."
  @spec principal_id(t()) :: String.t() | nil
  def principal_id(%__MODULE__{kind: :agent, on_behalf_of: owner}), do: owner
  def principal_id(%__MODULE__{id: id}), do: id

  defp set(:all), do: :all
  defp set(%MapSet{} = set), do: set
  defp set(list) when is_list(list), do: MapSet.new(list)
end
