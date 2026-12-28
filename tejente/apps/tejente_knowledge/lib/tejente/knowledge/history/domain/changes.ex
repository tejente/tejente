defmodule Tejente.Knowledge.History.Domain.Changes do
  @moduledoc """
  What changed in a claim between two of its states (CH1-CH4, ADR-138). States are compared, not events:
  what was changed and put back is no change.

  A state is `%{state, area}` and, of the earlier one, `same_text?`: whether it says what the later one says.
  """

  # the most important first: what can no longer be taken as good, then what says something else, then new
  @order [:archived, :disputed, :in_doubt, :expired, :changed, :moved, :valid_again, :new]
  @rank @order |> Enum.with_index() |> Map.new()
  @first_types [:rule, :decision, :procedure]
  @standing [:active, :suspect, :disputed, :expired, :historical]
  @doubts %{disputed: :disputed, suspect: :in_doubt, expired: :expired}

  @type kind ::
          :archived
          | :disputed
          | :in_doubt
          | :expired
          | :changed
          | :moved
          | :valid_again
          | :new

  @doc "The kinds of change from `before` (nil: it was not there) to `now`, the most important first."
  @spec kinds(map() | nil, map()) :: [kind()]
  def kinds(%{state: state}, now) when state in [:proposed, :rejected], do: kinds(nil, now)

  def kinds(nil, %{state: state} = now) when state in @standing,
    do: sort(doubt(nil, now) ++ [:new])

  def kinds(nil, _now), do: []
  def kinds(%{state: :archived}, %{state: :archived}), do: []

  def kinds(before, %{state: :archived} = now),
    do: sort([:archived] ++ said(before, now))

  def kinds(before, %{state: state} = now) when state in @standing,
    do: sort(said(before, now) ++ doubt(before, now) ++ again(before, now))

  def kinds(_before, _now), do: []

  defp said(before, now),
    do:
      if(before.same_text?, do: [], else: [:changed]) ++
        if(before.area == now.area, do: [], else: [:moved])

  defp doubt(before, %{state: state}) do
    case @doubts[state] do
      nil -> []
      kind -> if before && before.state == state, do: [], else: [kind]
    end
  end

  defp again(%{state: before}, %{state: now})
       when before in [:archived, :disputed, :suspect, :expired] and now in [:active, :historical],
       do: [:valid_again]

  defp again(_before, _now), do: []

  defp sort(kinds), do: Enum.sort_by(kinds, &@rank[&1])

  @doc "The place of a change in the order it is told in: its kind, rules first, then the latest."
  @spec key(%{kinds: [kind()], type: atom(), at: DateTime.t(), id: String.t()}) :: tuple()
  def key(%{kinds: [kind | _]} = change),
    do:
      {@rank[kind], if(change.type in @first_types, do: 0, else: 1),
       -DateTime.to_unix(change.at, :microsecond), change.id}
end
