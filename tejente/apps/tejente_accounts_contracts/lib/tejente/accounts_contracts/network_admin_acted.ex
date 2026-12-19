defmodule Tejente.AccountsContracts.NetworkAdminActed do
  @moduledoc """
  Published, in the same transaction as the change, when an admin of a network resets a password or revokes an
  agent of that network, for the admin log of the network (ADR-078). `by` and `on` are **actor ids of the
  network** (nil when that person has none); `detail` holds ids and flags only. Never a password, a key or a
  token.
  """
  use Tejente.Shared.DomainEvent

  @enforce_keys [:entry_id, :network_id, :event, :at]
  defstruct [:entry_id, :network_id, :event, :by, :on, :reason, :at, detail: %{}]

  @doc """
  The event of `actor` doing `event` in `network`. `log` is what the caller knows about the network, which
  `accounts` never asks: `names` (user id to actor id), `on` when the person is not in `names`, and `reason`.
  """
  @spec new(Tejente.Shared.Actor.t(), String.t(), String.t(), map(), map()) :: struct()
  def new(actor, event, network, log, fields) do
    names = log[:names] || %{}

    %__MODULE__{
      entry_id: Base.encode16(:crypto.strong_rand_bytes(16), case: :lower),
      network_id: network,
      event: event,
      by: names[Tejente.Shared.Actor.principal_id(actor)],
      on: log[:on] || names[fields[:user_id]],
      reason: log[:reason],
      detail: fields.detail,
      at: DateTime.to_iso8601(fields.at)
    }
  end

  @impl true
  def name, do: "accounts.network_admin.acted.v1"

  @impl true
  def aggregate_id(%__MODULE__{entry_id: id}), do: id

  @impl true
  def to_map(%__MODULE__{} = e) do
    %{
      "entry_id" => e.entry_id,
      "network_id" => e.network_id,
      "event" => e.event,
      "by" => e.by,
      "on" => e.on,
      "reason" => e.reason,
      "detail" => e.detail,
      "at" => e.at
    }
  end

  @impl true
  def from_map(
        %{
          "entry_id" => entry_id,
          "network_id" => network_id,
          "event" => event,
          "at" => at
        } = map
      ),
      do:
        {:ok,
         %__MODULE__{
           entry_id: entry_id,
           network_id: network_id,
           event: event,
           by: map["by"],
           on: map["on"],
           reason: map["reason"],
           detail: map["detail"] || %{},
           at: at
         }}

  def from_map(map), do: {:error, {:invalid_payload, __MODULE__, map}}
end
