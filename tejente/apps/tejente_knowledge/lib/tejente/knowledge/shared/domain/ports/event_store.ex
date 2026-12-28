defmodule Tejente.Knowledge.Shared.Domain.Ports.EventStore do
  @moduledoc """
  Append-only domain events of the network: the source of
  `history`. Integration events go through the framework outbox (ADR-030).
  """
  alias Tejente.Knowledge.Shared.Domain.{Scope, Tx}

  @type event :: %{
          id: String.t(),
          type: String.t(),
          at: DateTime.t(),
          actor: String.t(),
          area: String.t() | nil,
          stream: String.t(),
          data: map()
        }
  @type filter :: %{
          optional(:stream) => String.t(),
          optional(:area) => String.t(),
          optional(:types) => [String.t()],
          optional(:from) => DateTime.t(),
          optional(:until) => DateTime.t(),
          optional(:actor) => String.t(),
          optional(:agent_made) => boolean()
        }

  @doc "Appends events in order."
  @callback append(Tx.t(), [event()]) :: :ok

  @doc "Events matching the filter, in append order (lazy)."
  @callback read(Scope.t(), filter()) :: Enumerable.t()

  @doc """
  The events of `types` of any of `streams` from `from` on, in the order they were appended and in one read,
  without the text a new version replaced (`previous_text`).
  """
  @callback changes_of(
              Scope.t(),
              streams :: [String.t()],
              types :: [String.t()],
              from :: DateTime.t()
            ) :: [map()]

  @doc """
  The newest events of `types` of each of `streams` whose data has a value under any of `keys`, at most
  `per_stream` of each, newest first and in one read (GA11).
  """
  @callback notes_of(
              Scope.t(),
              streams :: [String.t()],
              types :: [String.t()],
              keys :: [atom()],
              per_stream :: pos_integer()
            ) :: [event()]

  @doc """
  The first event of each of `streams` (of one of `types` when given), by stream; a stream without
  one is absent.
  """
  @callback first_of(Scope.t(), [String.t()], [String.t()] | nil) :: %{String.t() => event()}

  @doc """
  Events with `seq` greater than `after_seq`, in order, at most `limit`, with their position.
  The position is the cursor of MCP events (ADR-026 notices, MC7); it only grows.
  """
  @callback read_after(Scope.t(), after_seq :: non_neg_integer(), limit :: pos_integer()) :: [
              %{seq: pos_integer(), event: event()}
            ]

  @doc """
  The newest events matching the filter (`types`, `from`), newest first, at most `limit`, each with its
  position (Activity, AC2). Of the filter of `read` only `types` and `from` apply, and `recent` also takes
  `actor` and `agent_made` (leave out what was marked as a person's from a screen, AC1).
  """
  @callback recent(Scope.t(), filter(), limit :: pos_integer()) :: [
              %{seq: pos_integer(), event: event()}
            ]

  @doc "The position of the last event (0 when there is none): what \"from now\" means."
  @callback head(Scope.t()) :: non_neg_integer()
end
