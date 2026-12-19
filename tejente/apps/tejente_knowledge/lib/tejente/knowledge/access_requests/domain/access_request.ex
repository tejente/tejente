defmodule Tejente.Knowledge.AccessRequests.Domain.AccessRequest do
  @moduledoc """
  A person asks for a door area, for a reason (AR1, ADR-069). Pure.

  `requester` is the member; `agent` (`%{id, name}`) the key it asked through, if one did. `level` is `:read`
  or `:propose` and `until` the end asked, optional. `history` says who did what and when, oldest first:
  `%{action, by, at, until, level, reason}`, with the fields that apply.
  """
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @max_reason 1000
  @levels [:read, :propose]

  @enforce_keys [:id, :area, :requester, :reason, :level, :created_at]
  defstruct [
    :id,
    :area,
    :requester,
    :agent,
    :reason,
    :level,
    :until,
    :created_at,
    :decided_by,
    :decided_at,
    :decision_reason,
    :grant_id,
    state: :pending,
    history: []
  ]

  @type t :: %__MODULE__{}

  def levels, do: @levels
  def max_reason, do: @max_reason

  @doc "A new pending request. `now` is the clock of the network."
  @spec new(map(), DateTime.t()) :: {:ok, t()} | {:error, DomainError.t()}
  def new(attrs, now) do
    reason = String.trim(attrs[:reason] || "")
    level = attrs[:level] || :read
    until = attrs[:until]

    cond do
      reason == "" ->
        invalid("reason is required: say what you need the access for")

      String.length(reason) > @max_reason ->
        invalid("reason has at most #{@max_reason} characters")

      level not in @levels ->
        invalid("level is read or propose")

      until && DateTime.compare(until, now) != :gt ->
        invalid("until must be in the future")

      true ->
        request = %__MODULE__{
          id: attrs.id,
          area: attrs.area,
          requester: attrs.requester,
          agent: attrs[:agent],
          reason: reason,
          level: level,
          until: until,
          created_at: now
        }

        entry = %{until: until, level: level, reason: reason}
        {:ok, record(request, :requested, attrs.requester, now, entry)}
    end
  end

  @doc "Approves a pending request. `until` is the end of the grant; `nil` means it has no end."
  def approve(%__MODULE__{state: :pending} = r, by, now, until, grant_id) do
    if until && DateTime.compare(until, now) != :gt do
      invalid("validUntil must be in the future: send a later validUntil")
    else
      decided = %{r | state: :approved, decided_by: by, decided_at: now, grant_id: grant_id}
      {:ok, record(decided, :approved, by, now, %{until: until, level: r.level})}
    end
  end

  def approve(%__MODULE__{} = r, _by, _now, _until, _grant), do: not_pending(r)

  def reject(%__MODULE__{state: :pending} = r, by, now, reason) do
    decided = %{r | state: :rejected, decided_by: by, decided_at: now, decision_reason: reason}
    {:ok, record(decided, :rejected, by, now, %{reason: reason})}
  end

  def reject(%__MODULE__{} = r, _by, _now, _reason), do: not_pending(r)

  def cancel(%__MODULE__{state: :pending, requester: by} = r, by, now),
    do: {:ok, record(%{r | state: :cancelled}, :cancelled, by, now, %{})}

  def cancel(%__MODULE__{state: :pending}, _by, _now),
    do: {:error, DomainError.new(:forbidden, "Only who asked can cancel it")}

  def cancel(%__MODULE__{} = r, _by, _now), do: not_pending(r)

  @doc "The grant of an approved request ended by the clock."
  def expire(%__MODULE__{} = r, by, now),
    do: record(%{r | state: :expired}, :expired, by, now, %{})

  @doc "The grant was revoked: the request stays approved, the history says who took it back."
  def revoked(%__MODULE__{} = r, by, now, reason),
    do: record(r, :revoked, by, now, %{reason: reason})

  defp record(r, action, by, at, extra) do
    entry =
      extra
      |> Map.merge(%{action: action, by: by, at: at})
      |> Map.reject(fn {_k, v} -> is_nil(v) end)

    %{r | history: r.history ++ [entry]}
  end

  defp not_pending(r),
    do:
      {:error,
       DomainError.new(:invalid_transition, "Access request #{r.id} is #{r.state}, not pending")}

  defp invalid(message), do: {:error, DomainError.new(:invalid_input, message)}
end
