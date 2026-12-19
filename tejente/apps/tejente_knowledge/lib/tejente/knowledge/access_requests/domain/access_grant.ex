defmodule Tejente.Knowledge.AccessRequests.Domain.AccessGrant do
  @moduledoc """
  What an approval gives (AR5, ADR-069): `level` in `area` to `beneficiary`, until `until` (`nil` = no end).
  It is current while `active` and not ended by the clock: the end needs no process to take effect. Pure.
  """
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @enforce_keys [:id, :area, :beneficiary, :level, :granted_by, :granted_at, :request]
  defstruct [
    :id,
    :area,
    :beneficiary,
    :level,
    :until,
    :granted_by,
    :granted_at,
    :reason,
    :request,
    :closed_by,
    :closed_at,
    :close_reason,
    state: :active
  ]

  @type t :: %__MODULE__{}

  def current?(%__MODULE__{state: :active, until: nil}, _now), do: true

  def current?(%__MODULE__{state: :active, until: until}, now),
    do: DateTime.compare(until, now) == :gt

  def current?(%__MODULE__{}, _now), do: false

  @doc "Active and past its end: what the periodic process closes."
  def ended?(%__MODULE__{state: :active, until: %DateTime{} = until}, now),
    do: DateTime.compare(until, now) != :gt

  def ended?(%__MODULE__{}, _now), do: false

  @doc "Takes a current grant back."
  def revoke(%__MODULE__{} = g, by, now, reason) do
    if current?(g, now) do
      {:ok, %{g | state: :revoked, closed_by: by, closed_at: now, close_reason: reason}}
    else
      {:error, DomainError.new(:invalid_transition, "Grant #{g.id} is no longer current")}
    end
  end

  def expire(%__MODULE__{} = g, by, now),
    do: %{g | state: :expired, closed_by: by, closed_at: now}
end
