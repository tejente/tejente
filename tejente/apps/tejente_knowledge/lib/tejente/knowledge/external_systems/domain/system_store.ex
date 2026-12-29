defmodule Tejente.Knowledge.ExternalSystems.Domain.SystemStore do
  @moduledoc "The port of the external systems of a network, their PINs and their history."
  alias Tejente.Knowledge.ExternalSystems.Domain.ExternalSystem
  alias Tejente.Knowledge.Shared.Domain.Tx

  @type pin :: %{
          id: String.t(),
          system_id: String.t(),
          requester: String.t(),
          email: String.t(),
          ip_hash: String.t() | nil,
          salt: binary(),
          pin_hash: binary(),
          expires_at: DateTime.t(),
          inserted_at: DateTime.t()
        }

  @type entry :: %{
          id: String.t(),
          system_id: String.t(),
          action: :registered | :confirmed | :changed | :disabled | :enabled,
          actor: String.t(),
          at: DateTime.t()
        }

  @callback insert(Tx.t(), ExternalSystem.t()) :: :ok
  @callback update(Tx.t(), ExternalSystem.t()) :: :ok
  @doc "In a transaction the row is locked until it ends."
  @callback get(Tx.reader(), String.t()) :: ExternalSystem.t() | nil
  @doc "Every system of the network, in the order they were registered."
  @callback list(Tx.reader()) :: [ExternalSystem.t()]

  @doc "Keeps the PIN and leaves the earlier ones of its system unusable."
  @callback add_pin(Tx.t(), pin()) :: :ok
  @callback retire_pins(Tx.t(), String.t(), DateTime.t()) :: :ok
  @callback purge_pins(Tx.t(), DateTime.t()) :: :ok
  @callback count_pins(Tx.reader(), :system | :email | :ip, String.t(), DateTime.t()) ::
              non_neg_integer()
  @doc "Takes one attempt of the live PIN that `requester` asked for."
  @callback claim_attempt(Tx.t(), String.t(), String.t(), DateTime.t(), pos_integer()) ::
              {:ok, %{id: String.t(), salt: binary(), pin_hash: binary()}} | :error
  @doc "Whether `claim_attempt` would find a PIN."
  @callback live_pin?(Tx.reader(), String.t(), String.t(), DateTime.t(), pos_integer()) ::
              boolean()
  @callback use_pin(Tx.t(), String.t(), DateTime.t()) :: :ok

  @callback log(Tx.t(), entry()) :: :ok
  @doc "The history of a system, the latest first."
  @callback history(Tx.reader(), String.t()) :: [entry()]
end
