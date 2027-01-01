defmodule Tejente.Networks.AdminLog.Domain.Entry do
  @moduledoc """
  One line of the admin log. `by` is the actor id of who did it (`instance-admin` for the instance admin without
  a membership, `system` for the sweep), `on` the actor id it was done to (nil for the settings, or when that
  person had already left). `source_id` identifies an entry that arrives by an event, so it is written once.
  """

  @events ~w(
    invitation.sent invitation.resent invitation.revoked
    member.added member.updated member.removed member.awaiting_changed member.awaiting_discarded
    settings.changed password.reset
    role.assigned role.unassigned role.expired
    agent.revoked
    export.requested export.downloaded export.removed
  )

  @max_reason 500

  @type t :: %{
          network_id: String.t(),
          at: DateTime.t(),
          by: String.t(),
          event: String.t(),
          on: String.t() | nil,
          reason: String.t() | nil,
          detail: map(),
          source_id: String.t() | nil
        }

  @doc "The events an entry may name."
  def events, do: @events

  @spec new(String.t(), map()) :: t()
  def new(network, %{event: event, by: by, at: at} = attrs) when event in @events do
    %{
      network_id: network,
      at: usec(at),
      by: by,
      event: event,
      on: attrs[:on],
      reason: reason(attrs[:reason]),
      detail: Map.new(attrs[:detail] || %{}),
      source_id: attrs[:source_id]
    }
  end

  defp reason(text) when is_binary(text) do
    case String.trim(text) do
      "" -> nil
      trimmed -> String.slice(trimmed, 0, @max_reason)
    end
  end

  defp reason(_none), do: nil

  # the column keeps microseconds
  defp usec(%DateTime{microsecond: {usec, _}} = at), do: %{at | microsecond: {usec, 6}}
end
