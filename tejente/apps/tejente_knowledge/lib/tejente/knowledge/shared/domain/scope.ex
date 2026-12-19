defmodule Tejente.Knowledge.Shared.Domain.Scope do
  @moduledoc """
  The network a read belongs to, and who acts in it (ADR-031, ADR-048). Every store call takes a
  `Scope` (read outside a transaction) or a `Tejente.Knowledge.Shared.Domain.Tx` (inside the unit of work),
  so no store function can run without a network.

  `handle` is opaque: it selects an adapter instance (the in-memory world of a test); production
  adapters ignore it.

  `caller` is metering metadata, never an authorization input: `%{actor:, api_key_id:,
  api_key_name:}` says who made an external AI call so its cost can be attributed. An import also
  sets `document_id`, `document_version`, `job_id` and `area`, so the cost of a document is the sum
  of its calls (AI7). A use case that embeds for something of its own names it in `operation`. The delivery
  edge builds it; the domain rules and the permissions still decide what may be done.
  """
  @enforce_keys [:network_id]
  defstruct [:network_id, :handle, :caller]

  @type caller :: %{
          optional(:actor) => String.t() | nil,
          optional(:api_key_id) => String.t() | nil,
          optional(:api_key_name) => String.t() | nil,
          optional(:document_id) => String.t() | nil,
          optional(:document_version) => integer() | nil,
          optional(:job_id) => String.t() | nil,
          optional(:area) => String.t() | nil,
          optional(:operation) => String.t() | nil
        }

  @type network_id :: String.t()
  @type t :: %__MODULE__{
          network_id: network_id(),
          handle: term(),
          caller: caller() | nil
        }

  @spec new(network_id(), term(), caller() | nil) :: t()
  def new(network_id, handle \\ nil, caller \\ nil)
      when is_binary(network_id) and network_id != "",
      do: %__MODULE__{network_id: network_id, handle: handle, caller: caller}

  @doc "The caller of external AI calls; an empty map when there is nobody to attribute them to."
  @spec caller(t() | nil) :: caller()
  def caller(nil), do: %{}
  def caller(%__MODULE__{caller: nil}), do: %{}
  def caller(%__MODULE__{caller: caller}), do: caller
end
