defmodule Tejente.Knowledge.Workflows.Domain.Workflow do
  @moduledoc """
  The workflow template of an area (WF1, WF4, ADR-080): one per area. Pure.

  States: `proposed` (its first version waits for the owner) → `active` (a version was approved) or
  `rejected` (the first one was refused); the owner may put a proposed or active one away as
  `archived`. A rejected or archived one leaves the area free for another. What the phases are lives
  in its `WorkflowVersion`s.
  """
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @enforce_keys [:id, :area, :author, :created_at]
  defstruct [
    :id,
    :area,
    :author,
    :created_at,
    :updated_at,
    :archived_by,
    :archived_at,
    :reason,
    state: :proposed
  ]

  @type t :: %__MODULE__{}

  @open [:proposed, :active]
  @max_reason 1000

  @doc "The states that hold the place of the area."
  def open_states, do: @open

  def open?(%__MODULE__{state: state}), do: state in @open

  @doc "A new workflow, `proposed`. `attrs`: `id`, `area`, `by`, `at`."
  def propose(attrs),
    do: %__MODULE__{
      id: attrs.id,
      area: attrs.area,
      author: attrs.by,
      created_at: attrs.at,
      updated_at: attrs.at
    }

  @doc "A version of it was approved: it is `active`."
  @spec activate(t(), DateTime.t()) :: {:ok, t()} | {:error, DomainError.t()}
  def activate(%__MODULE__{state: state} = w, at) when state in @open,
    do: {:ok, %{w | state: :active, updated_at: at}}

  def activate(%__MODULE__{} = w, _at), do: closed(w)

  @doc "A version of it was rejected: an active one stays as it was, a proposed one is `rejected`."
  @spec refuse(t(), DateTime.t()) :: {:ok, t()} | {:error, DomainError.t()}
  def refuse(%__MODULE__{state: :proposed} = w, at),
    do: {:ok, %{w | state: :rejected, updated_at: at}}

  def refuse(%__MODULE__{state: :active} = w, _at), do: {:ok, w}
  def refuse(%__MODULE__{} = w, _at), do: closed(w)

  @doc "The owner puts it away, with a reason. It does not come back."
  @spec archive(t(), String.t(), String.t() | nil, DateTime.t()) ::
          {:ok, t()} | {:error, DomainError.t()}
  def archive(%__MODULE__{state: state} = w, by, reason, at) when state in @open do
    reason = String.trim(reason || "")

    cond do
      reason == "" ->
        error(:reason_required, "archive requires a reason")

      String.length(reason) > @max_reason ->
        error(:invalid_input, "reason has at most #{@max_reason} characters")

      true ->
        {:ok,
         %{
           w
           | state: :archived,
             archived_by: by,
             archived_at: at,
             updated_at: at,
             reason: reason
         }}
    end
  end

  def archive(%__MODULE__{} = w, _by, _reason, _at), do: closed(w)

  defp closed(w), do: error(:invalid_transition, "Workflow #{w.id} is #{w.state}")

  defp error(code, message), do: {:error, DomainError.new(code, message)}
end
