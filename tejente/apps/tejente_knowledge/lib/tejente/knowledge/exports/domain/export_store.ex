defmodule Tejente.Knowledge.Exports.Domain.ExportStore do
  @moduledoc """
  The exports of a network. Each call is atomic. A lease (EX8) is what lets one server at a time prepare one,
  on the clock of the database: `claim` takes it, `renew` keeps it, and whatever the holder writes answers
  whether it still holds it. An `event` is published with the change it tells, for the admin log.
  """
  alias Tejente.Knowledge.Exports.Domain.Export
  alias Tejente.Knowledge.Shared.Domain.Scope

  @type event :: %{
          export_id: String.t(),
          action: :requested | :downloaded | :removed,
          by: String.t(),
          at: DateTime.t()
        }

  @doc "Keeps a new export, unless one is being prepared: that one is answered then."
  @callback create(Scope.t(), Export.t(), event()) ::
              {:ok, Export.t()} | {:preparing, Export.t()}

  @doc "Every export of the network, the removed ones too, newest first."
  @callback list(Scope.t()) :: [Export.t()]

  @callback get(Scope.t(), id :: String.t()) :: Export.t() | nil

  @doc "Takes the lease of a `:preparing` export and counts the attempt."
  @callback claim(Scope.t(), id :: String.t(), holder :: String.t(), seconds :: pos_integer()) ::
              {:ok, Export.t()} | :busy

  @callback renew(
              Scope.t(),
              id :: String.t(),
              holder :: String.t(),
              seconds :: pos_integer(),
              progress :: map()
            ) :: boolean()

  @doc "Notes a content before the vault is asked to keep it."
  @callback add_ref(Scope.t(), id :: String.t(), holder :: String.t(), ref :: String.t()) ::
              boolean()

  @doc """
  Makes it `:ready` and, in the same transaction, every other ready or failed one `:removed`: their ids.
  `:lost` when `holder` no longer prepares it.
  """
  @callback finish(Scope.t(), id :: String.t(), holder :: String.t(), %{
              ref: String.t(),
              size: non_neg_integer(),
              ready_at: DateTime.t(),
              expires_at: DateTime.t()
            }) :: {:ok, [String.t()]} | :lost

  @callback fail(
              Scope.t(),
              id :: String.t(),
              holder :: String.t(),
              failure :: String.t(),
              detail :: String.t() | nil,
              expires_at :: DateTime.t()
            ) :: boolean()

  @doc "Gives the lease back."
  @callback release(Scope.t(), id :: String.t(), holder :: String.t()) :: :ok

  @doc "Marks it `:removed`; with no event when nothing is to be told. False when it already was."
  @callback remove(Scope.t(), id :: String.t(), event() | nil) :: boolean()

  @doc "Removes the row of a `:removed` export, unless a server still holds its lease."
  @callback delete(Scope.t(), id :: String.t()) :: :ok | :leased

  @doc "Tells something that changes no row (a download)."
  @callback record(Scope.t(), event()) :: :ok

  @doc "Across networks: what there is to prepare, and the networks with something to sweep at `now`."
  @callback pending(now :: DateTime.t()) :: %{
              prepare: [{String.t(), String.t()}],
              sweep: [String.t()]
            }
end
