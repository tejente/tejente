defmodule Tejente.Knowledge.Workflows.Domain.WorkflowVersion do
  @moduledoc """
  One version of a workflow template (WF1, WF2): name, description and phases, `pending` until the
  owner of the area approves or rejects it. The approved version with the highest number is the one
  that rules; the others are kept. Pure.

  `notifies` are the external systems it tells and of which events (XN1, ADR-142):
  `%{system: id, events: [%{event: name, phases: [name] | nil}]}`. A store keeps it beside the version
  (`detached_fields/0`), so that a release that does not know it still loads the version.
  """
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @enforce_keys [:id, :workflow_id, :area, :number, :name, :phases, :author, :created_at]
  defstruct [
    :id,
    :workflow_id,
    :area,
    :number,
    :name,
    :description,
    :phases,
    :author,
    :created_at,
    :decided_by,
    :decided_at,
    :reason,
    notifies: [],
    state: :pending
  ]

  @type t :: %__MODULE__{}

  @max_name 200
  @max_description 1000
  @max_reason 1000

  @doc "What a store keeps beside the version."
  def detached_fields, do: [:notifies]

  @doc "A new version, `pending`. `attrs` carries the fields of the struct, `by` and `at`."
  @spec propose(map()) :: {:ok, t()} | {:error, DomainError.t()}
  def propose(attrs) do
    name = String.trim(attrs[:name] || "")
    description = String.trim(attrs[:description] || "")

    cond do
      name == "" ->
        invalid("name is required")

      String.length(name) > @max_name ->
        invalid("name has at most #{@max_name} characters")

      String.length(description) > @max_description ->
        invalid("description has at most #{@max_description} characters")

      true ->
        {:ok,
         %__MODULE__{
           id: attrs.id,
           workflow_id: attrs.workflow_id,
           area: attrs.area,
           number: attrs.number,
           name: name,
           description: if(description != "", do: description),
           phases: attrs.phases,
           notifies: attrs[:notifies] || [],
           author: attrs.by,
           created_at: attrs.at
         }}
    end
  end

  @spec approve(t(), String.t(), DateTime.t()) :: {:ok, t()} | {:error, DomainError.t()}
  def approve(%__MODULE__{state: :pending} = v, by, at),
    do: {:ok, %{v | state: :approved, decided_by: by, decided_at: at}}

  def approve(v, _by, _at), do: decided(v)

  @spec reject(t(), String.t(), DateTime.t(), String.t()) ::
          {:ok, t()} | {:error, DomainError.t()}
  def reject(%__MODULE__{state: :pending} = v, by, at, reason) do
    if String.length(reason) > @max_reason,
      do: invalid("reason has at most #{@max_reason} characters"),
      else: {:ok, %{v | state: :rejected, decided_by: by, decided_at: at, reason: reason}}
  end

  def reject(v, _by, _at, _reason), do: decided(v)

  @doc "The version that rules: the approved one with the highest number, or nil."
  def live(versions),
    do:
      versions
      |> Enum.filter(&(&1.state == :approved))
      |> Enum.max_by(& &1.number, fn -> nil end)

  @doc "The version waiting for the owner, or nil: there is at most one."
  def pending(versions), do: Enum.find(versions, &(&1.state == :pending))

  @doc "The number of the next version."
  def next_number(versions), do: Enum.max([0 | Enum.map(versions, & &1.number)]) + 1

  @doc "Every text of it that a person wrote."
  def texts(%__MODULE__{} = v),
    do: [
      v.name,
      v.description
      | Enum.flat_map(v.phases, &[&1.name, &1.closes, &1.work_title, &1.work_description])
    ]

  defp decided(v),
    do: {:error, DomainError.new(:invalid_transition, "Version #{v.id} is #{v.state}")}

  defp invalid(message), do: {:error, DomainError.new(:invalid_input, message)}
end
