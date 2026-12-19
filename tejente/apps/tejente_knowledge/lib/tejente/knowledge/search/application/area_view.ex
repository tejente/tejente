defmodule Tejente.Knowledge.Search.Application.AreaView do
  @moduledoc """
  What `AreaOverview` and `TopClaims` share: an area opened by a member, with what is below it that
  they can see, and what each of its groups is made of (D1). A group is `{kind, id}`:
  `{:sub_area, child}` (with everything below the child), `{:own, area}` (the claims of an area that
  are in none of its sub-areas), `{:tag, tag}` or `{:untagged, nil}`.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}

  # the states the map counts: what holds and what is in doubt
  @states [:active, :suspect]

  @doc "The claim states the map counts."
  def states, do: @states

  @doc """
  `%{actor, area, parents, children, shown}`: `area` as the registry has it, `parents` of every area
  of the network, `shown` the ids of `area` and of what is below it that the member sees, and
  `children` its direct sub-areas among them. An area the member cannot see does not exist.
  """
  def open!(%Deps{} = d, actor_id, id) do
    actor = Context.resolve!(d, actor_id)
    areas = d.areas.tree(d.scope, nil)
    area = Enum.find(areas, &(&1.id == id))

    unless area && Context.can_see_area?(d, actor, id),
      do: Context.fail!(:not_found, "Area #{id} not found")

    below = Enum.group_by(areas, & &1.parent)
    shown = shown(d, actor, below, id)

    %{
      actor: actor,
      area: area,
      parents: Map.new(areas, &{&1.id, &1.parent}),
      children: for(child <- Map.get(below, id, []), child.id in shown, do: child.id),
      shown: MapSet.new(shown)
    }
  end

  # An area below one the member cannot see is not shown either: nothing would say where it hangs.
  defp shown(d, actor, below, id) do
    children =
      below |> Map.get(id, []) |> Enum.filter(&Context.can_see_area?(d, actor, &1.id))

    [id | Enum.flat_map(children, &shown(d, actor, below, &1.id))]
  end

  @doc "A predicate over `%{area, visibility}` rows, asking `can_see?` once per pair (D4)."
  def sees(%Deps{} = d, actor, rows) do
    seen =
      rows
      |> Enum.uniq_by(&{&1.area, &1.visibility})
      |> Map.new(
        &{{&1.area, &1.visibility},
         Context.can_see?(d, actor, %{area: &1.area, context: [], visibility: &1.visibility})}
      )

    &Map.fetch!(seen, {&1.area, &1.visibility})
  end

  @doc """
  The child of the opened area that `area` is or hangs from (the opened area for its own claims), or
  `nil` when `area` is not below it.
  """
  def child_of(view, area) do
    root = view.area.id

    case Map.get(view.parents, area) do
      _ when area == root -> root
      ^root -> area
      nil -> nil
      parent -> child_of(view, parent)
    end
  end

  @doc """
  The areas and the tag (`:any`, `nil` for none) that the claims of `group` have; `nil` is the whole
  area. A group that is not there, or a sub-area the member cannot see, does not exist.
  """
  def members_of(view, nil), do: {MapSet.to_list(view.shown), :any}

  def members_of(view, {:sub_area, child}) do
    unless child in view.children, do: unknown_group!()
    {Enum.filter(view.shown, &(child_of(view, &1) == child)), :any}
  end

  def members_of(view, {:own, id}) do
    unless id == view.area.id, do: unknown_group!()
    {[id], :any}
  end

  def members_of(view, {:tag, tag}) when is_binary(tag), do: {MapSet.to_list(view.shown), tag}
  def members_of(view, {:untagged, nil}), do: {MapSet.to_list(view.shown), nil}
  def members_of(_view, _group), do: unknown_group!()

  @doc "Ends the read: the group asked for is not in the area."
  def unknown_group!, do: Context.fail!(:not_found, "Group not found")

  @doc "The open questions of `areas`. Questions have no tags, so a tag group has no count of its own."
  def open_questions(%Deps{} = d, areas),
    do: Enum.sum_by(areas, &length(d.gaps.list(d.scope, %{area: &1, states: [:open]})))

  @doc "A claim as the map draws it, with what its strip says (WB3)."
  def strip(claim),
    do:
      Map.take(claim, [:id, :text, :type, :state, :owner, :area, :source, :valid_until, :version])
end
