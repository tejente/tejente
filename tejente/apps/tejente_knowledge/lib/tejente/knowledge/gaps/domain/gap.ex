defmodule Tejente.Knowledge.Gaps.Domain.Gap do
  @moduledoc "A question without a current answer (ADR-008/029). `area: nil` = unassigned."
  defstruct [
    :id,
    :question,
    :vector,
    :vector_model,
    :area,
    :proposal,
    :close_reason,
    :canonical_gap_id,
    :closed_at,
    :possible_evidence,
    :origin,
    kind: :real,
    state: :open,
    requesters: [],
    roles: [],
    count: 0
  ]

  @typedoc """
  Where a gap came from (request 16): `declared` by the area owner, `searched` by someone who asked and
  the network did not know, `evidence` when a document has text for it, `reported` with `report_gap`.
  """
  @type origin :: :declared | :searched | :evidence | :reported

  @type state :: :predicted | :open | :proposed | :resolved | :closed
  @type close_reason :: :not_applicable | :live_data | :not_covered | :duplicate
  @type t :: %__MODULE__{}

  @doc "The origin of a gap; those written before request 16 have none, so it is read from their kind."
  @spec origin(t()) :: origin()
  def origin(%__MODULE__{origin: origin}) when not is_nil(origin), do: origin
  def origin(%__MODULE__{kind: :predicted}), do: :searched
  def origin(%__MODULE__{}), do: :reported

  @doc "Adds a requester and, when its role is new, the roles they bring (GP2)."
  @spec add_requester(t(), String.t(), [String.t()]) :: t()
  def add_requester(%__MODULE__{} = gap, actor_id, roles) do
    requesters =
      if actor_id in gap.requesters, do: gap.requesters, else: gap.requesters ++ [actor_id]

    %{
      gap
      | requesters: requesters,
        count: length(requesters),
        roles: Enum.uniq(gap.roles ++ roles)
    }
  end

  @doc "How much the use asks for a gap: distinct roles first, then how many asked (GP3)."
  @spec priority(t()) :: {non_neg_integer(), non_neg_integer()}
  def priority(%__MODULE__{roles: roles, count: count}), do: {length(roles), count}
end
