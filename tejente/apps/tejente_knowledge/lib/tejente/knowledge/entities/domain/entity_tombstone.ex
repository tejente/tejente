defmodule Tejente.Knowledge.Entities.Domain.EntityTombstone do
  @moduledoc """
  What stays of an entity that was deleted for data protection (SPRINT-023, EN23): a record with **no data**
  of the entity, only the fact that it existed and was removed: its id, the name of its type and its area, who
  deleted it and when, why, and how many things were deleted and unlinked. No name, no alias, no external
  identifier, no text of any claim. Pure.

  `deleted` and `unlinked` are counts by kind: `%{entity_records, claims}` and `%{claims, works, gaps}`.
  """
  @enforce_keys [:id, :type, :area, :by, :at, :reason]
  defstruct [:id, :type, :area, :by, :at, :reason, deleted: %{}, unlinked: %{}]

  @type t :: %__MODULE__{}

  @doc "The tombstone of the entity deleted by `by` at `at`, with what was deleted and unlinked."
  @spec build(map(), map()) :: t()
  def build(entity, %{by: by, at: at, reason: reason, deleted: deleted, unlinked: unlinked}) do
    %__MODULE__{
      id: entity.id,
      type: entity.type,
      area: entity.area,
      by: by,
      at: at,
      reason: reason,
      deleted: deleted,
      unlinked: unlinked
    }
  end

  @doc "The tombstone as a reader sees it."
  @spec view(t()) :: map()
  def view(%__MODULE__{} = t),
    do: Map.take(t, [:id, :type, :area, :by, :at, :reason, :deleted, :unlinked])
end
