defmodule Tejente.Knowledge.Shared.Domain.Ports.UsageLog do
  @moduledoc """
  Append-only query log, written outside transactions (ADR-007/011/014). Entries keep the question vector and
  its model.
  """
  alias Tejente.Knowledge.Shared.Domain.Scope

  @type entry :: map()
  @type filter :: %{
          optional(:area) => String.t(),
          optional(:claim) => String.t(),
          optional(:from) => DateTime.t(),
          optional(:until) => DateTime.t(),
          optional(:vector) => boolean()
        }

  @doc "Records an entry."
  @callback record(Scope.t(), entry()) :: :ok

  @doc """
  Entries whose areas include `area` or whose results include `claim`. `vector: false` leaves the question
  vector out of each: it is most of what an entry weighs, and only who compares meanings needs it.
  """
  @callback list(Scope.t(), filter()) :: [entry()]

  @doc """
  The newest entries since `from`, newest first, at most `limit`, each with its position and without
  the vector and the candidates, which Activity does not need and which weigh the most (AC2).
  """
  @callback activity(Scope.t(), %{
              required(:from) => DateTime.t(),
              required(:limit) => pos_integer(),
              optional(:actor) => String.t(),
              optional(:agent_made) => boolean()
            }) :: [
              %{seq: pos_integer(), entry: entry()}
            ]

  @doc "How many answered questions each claim was part of since `since`; audit entries do not count."
  @callback answer_counts(Scope.t(), since :: DateTime.t()) :: %{String.t() => pos_integer()}

  @doc """
  For each claim that answered a question since `since` (nil: ever), up to two of who got it answered: enough to
  tell whether one person or more did (ADR-130). Audit entries do not count. Only what an entry says answered it,
  in `answered_by`, counts: one recorded without it counts for nothing, since its other fields cannot tell which
  claim did without looking at claims the caller may not read.
  """
  @callback answerers(Scope.t(), since :: DateTime.t() | nil) :: [
              {String.t(), [String.t()]}
            ]
end
