defmodule Tejente.Knowledge.Shared.Domain.Area do
  @moduledoc """
  A jurisdiction of knowledge with its write policy. `policy` is
  the effective policy, merged with ancestors (ADR-024).
  """
  # `status` is `:retiring` while the network admin's retirement of the area waits for the core to
  # confirm it is empty: reads work, writes are refused (`Context.writable_area!/2`).
  # `description` is what the area is for and what to store in it; a child does not inherit it.
  defstruct [:id, :parent, :owner, :steward, :description, :policy, status: :active]

  @type t :: %__MODULE__{}
end

defmodule Tejente.Knowledge.Shared.Domain.WritePolicy do
  @moduledoc "Rules of an area (glossary: write policy). `ttl` is an ISO duration or a map by tag."
  defstruct [
    :ttl,
    :official_source,
    :escalation_deadline,
    level: :open,
    required_fields: [],
    forbidden_data: [],
    retention: [],
    # limits of what custody keeps (CU10): `%{file_types, max_bytes}`, both optional
    custody: %{},
    delegations: [],
    default_visibility: "internal"
  ]

  @type t :: %__MODULE__{}

  @default_escalation "P14D"

  @doc "How long a dispute waits for its owner before it escalates, as an ISO duration."
  def escalation_deadline(%{escalation_deadline: nil}), do: @default_escalation
  def escalation_deadline(%{escalation_deadline: deadline}), do: deadline
end
