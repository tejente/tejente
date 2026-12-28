defmodule Tejente.Networks.Settings.Domain.Settings do
  @moduledoc """
  The configuration of one network (ADR-031): its area tree with policies (TTLs,
  write levels, retention, delegations…) in the `network.json` shape, the LLM
  settings, the vault prefix and the reference of its encryption key, and its
  quotas. One embedding model per instance (ADR-019), so none here.

  Validation of the area tree and policies (ID3) comes with the seed import (C1).
  """
  @enforce_keys [:network_id]
  defstruct [
    :network_id,
    :vault_prefix,
    :encryption_key_ref,
    areas: [],
    llm: %{},
    quotas: %{},
    # ids of retired areas: never usable again, so history and events cannot point at something else
    retired_area_ids: [],
    # optimistic lock: a write must name the version it read
    version: 0,
    # off unless a network admin turns them on (MB7, CU12)
    show_member_emails: false,
    email_document_notices: false,
    # what the admin says the network is for, and the defaults of the whole network (NS1, NS2); `nil` = never set
    description: nil,
    default_ttl: nil,
    default_level: nil,
    escalation_deadline: nil,
    expiry_warning: nil,
    # pointers (ADR-063): days without a verification before one is stale, and days the owner has to answer
    pointer_freshness_days: nil,
    pointer_unanswered_days: nil,
    # similarity a pointer needs to be suggested to a claim being proposed (ADR-064)
    pointer_suggestion_threshold: nil
  ]

  @type t :: %__MODULE__{}

  @spec new(String.t(), map()) :: t()
  def new(network_id, fields) do
    %__MODULE__{
      network_id: network_id,
      areas: Map.get(fields, :areas, []),
      llm: Map.get(fields, :llm, %{}),
      quotas: Map.get(fields, :quotas, %{}),
      vault_prefix: Map.get(fields, :vault_prefix, network_id),
      encryption_key_ref: Map.get(fields, :encryption_key_ref)
    }
  end

  @first_area "general"

  @doc """
  ON41: `settings` with the area a network is born with, described as `description`: `general`, of the
  administrator, with the default policy. Unchanged when there is no description or it has areas of its own.
  """
  @spec with_first_area(t(), String.t() | nil) :: t()
  def with_first_area(%__MODULE__{areas: []} = settings, description)
      when is_binary(description) do
    area = %{
      "id" => @first_area,
      "owner" => "role:admin",
      "description" => description,
      "policy" => %{}
    }

    %{settings | areas: [area]}
  end

  def with_first_area(%__MODULE__{} = settings, _description), do: settings
end
