defmodule Tejente.Networks.Roles.Domain.Matrix do
  @moduledoc """
  Role by area (RP2, RP3, ADR-065), pure. A level is one of `read < propose < write < decide < owner`, each
  including the ones before; there is no denial: no cell, no access. A role's level in an area is the highest
  of what grants it:

  * `:area` — the area configuration itself (the role is its owner, or its audience is that role);
  * `:role` — a cell the admin set on the role;
  * `:template` — the birth template of the role;
  * `:parent` — what a sub-area inherits from its parent.

  A sub-area only restricts (RP13, RP14, ADR-065). A cell of the role on a sub-area never goes above what the
  role has in the parent; without a cell of its own the sub-area inherits the cells of the parent, unless the
  sub-area closes itself (a narrower audience, or a visibility `invisible`/`discoverable` of its own). Its
  visibility is never more open than the parent's. What the configuration of the sub-area itself names (its
  owner, its audience) is not capped, and the owner of the parent is not inherited.

  Areas are the `network.json` maps (string keys), `cells` is `%{{role_id, area_id} => level}` and
  `visibility` is `%{area_id => level of visibility}`, only what was set by hand.
  """
  alias Tejente.Networks.Roles.Domain.Role

  @levels ~w(read propose write decide owner)
  @visibilities ~w(invisible discoverable open)

  @type areas :: [map()]
  @type cells :: %{{String.t(), String.t()} => String.t()}
  @type visibility :: %{String.t() => String.t()}
  @type source :: :area | :role | :template | :parent

  def levels, do: @levels
  def visibilities, do: @visibilities

  @doc "The place of a level in the order; `0` for no access."
  @spec rank(String.t() | nil) :: non_neg_integer()
  def rank(nil), do: 0
  def rank(level), do: Enum.find_index(@levels, &(&1 == level)) + 1

  @doc "Whether `level` gives what `asked` needs."
  @spec includes?(String.t() | nil, String.t()) :: boolean()
  def includes?(level, asked), do: rank(level) >= rank(asked)

  @doc "The audience the configuration of an area gives it, its parents' when it says none (ADR-024)."
  @spec audience(areas(), String.t()) :: String.t()
  def audience(areas, area_id), do: audience(areas, area_id, MapSet.new())

  defp audience(areas, id, seen) do
    with %{} = area <- Enum.find(areas, &(&1["id"] == id)),
         false <- MapSet.member?(seen, id) do
      case area["policy"] do
        %{"defaultVisibility" => own} when is_binary(own) -> own
        _ -> audience(areas, area["parent"], MapSet.put(seen, id))
      end
    else
      _ -> "internal"
    end
  end

  @doc """
  The visibility set by hand as it really applies (RP14): an area under a restricted one is restricted too
  (the most restrictive of the chain), and an `open` that its parent is not is dropped.
  """
  @spec restricted(areas(), visibility()) :: visibility()
  def restricted(areas, overrides) do
    for %{"id" => id} <- areas,
        value <- [applied(areas, overrides, id, MapSet.new())],
        value != nil,
        into: %{},
        do: {id, value}
  end

  @doc """
  The areas closed by hand: a visibility `invisible` or `discoverable` of their own, not the one inherited.
  A sub-area closed so takes nothing from above, an access grant included (ADR-069).
  """
  @spec closed(visibility()) :: [String.t()]
  def closed(overrides),
    do: for({id, value} <- overrides, value in ["invisible", "discoverable"], do: id)

  defp applied(areas, overrides, id, seen) do
    own = overrides[id]

    case parent(areas, id, seen) do
      nil ->
        own

      parent_id ->
        above = applied(areas, overrides, parent_id, MapSet.put(seen, id))

        cond do
          above in ["invisible", "discoverable"] -> narrower(own, above)
          own == "open" and shown(areas, above, parent_id) != "open" -> nil
          true -> own
        end
    end
  end

  defp narrower("invisible", _above), do: "invisible"
  defp narrower(_own, above), do: above

  # what an area shows as its visibility, with `set` applied to it
  defp shown(areas, nil, id),
    do: if(audience(areas, id) == "public", do: "open", else: "invisible")

  defp shown(_areas, set, _id), do: set

  defp parent(areas, id, seen) do
    with %{"parent" => parent} when is_binary(parent) <- find(areas, id),
         false <- MapSet.member?(seen, parent),
         false <- parent == id,
         %{} <- find(areas, parent) do
      parent
    else
      _ -> nil
    end
  end

  defp find(areas, id), do: Enum.find(areas, &(&1["id"] == id))

  @doc "The visibility of an area: what was set, or what its configuration implies."
  @spec visibility(areas(), visibility(), String.t()) :: %{
          visibility: String.t(),
          every_person_reads: boolean(),
          set: boolean()
        }
  def visibility(areas, overrides, area_id),
    do: described(areas, restricted(areas, overrides), area_id)

  defp described(areas, applied, area_id) do
    case applied[area_id] do
      nil ->
        audience = audience(areas, area_id)

        %{
          visibility: if(audience == "public", do: "open", else: "invisible"),
          every_person_reads: audience in ["public", "internal"],
          set: false
        }

      set ->
        %{visibility: set, every_person_reads: set == "open", set: true}
    end
  end

  @doc "What grants `role` something in `area`, by source, already restricted by its parents."
  @spec grants(areas(), map(), Role.t(), cells(), visibility()) :: %{source() => String.t()}
  def grants(areas, area, %Role{} = role, cells, overrides),
    do: granted(tree(areas, role, cells, overrides), area["id"])

  # what every step of the climb to the root reads; `applied` is computed once
  defp tree(areas, role, cells, overrides),
    do: %{
      areas: areas,
      role: role,
      cells: cells,
      own: overrides,
      applied: restricted(areas, overrides)
    }

  defp granted(tree, id) do
    layer = layer(tree, id, MapSet.new())
    set = tree.cells[{tree.role.id, id}]
    template = template_grant(tree, id)

    %{
      area: area_grant(tree, id),
      role: set && layer && lowest(set, layer),
      template: template,
      parent: if(is_nil(set) && layer && rank(layer) > rank(template), do: layer)
    }
    |> Enum.reject(fn {_source, level} -> is_nil(level) end)
    |> Map.new()
  end

  # What the role adds to the configuration of an area: its cell (never above the parent), else what it
  # inherits, and the template.
  defp layer(tree, id, seen) do
    set = tree.cells[{tree.role.id, id}]
    template = template_grant(tree, id)

    case parent(tree.areas, id, seen) do
      nil ->
        highest([set, template])

      parent_id ->
        seen = MapSet.put(seen, id)

        cond do
          set ->
            ceiling = ceiling(tree, parent_id, seen)
            highest([ceiling && lowest(set, ceiling), template])

          closed?(tree, id, parent_id) ->
            template

          true ->
            highest([layer(tree, parent_id, seen), template])
        end
    end
  end

  # The most a sub-area may give the role: what it has in the parent, reading included when the parent is
  # read by every person or by everybody.
  defp ceiling(tree, parent_id, seen) do
    reads = if described(tree.areas, tree.applied, parent_id).every_person_reads, do: "read"
    highest([area_grant(tree, parent_id), layer(tree, parent_id, seen), reads])
  end

  # A sub-area that closes itself takes nothing from the parent's cells.
  defp closed?(tree, id, parent_id),
    do:
      tree.own[id] in ["invisible", "discoverable"] or
        audience(tree.areas, id) != audience(tree.areas, parent_id)

  defp highest(levels),
    do: levels |> Enum.reject(&is_nil/1) |> Enum.max_by(&rank/1, fn -> nil end)

  defp lowest(a, b), do: if(rank(a) <= rank(b), do: a, else: b)

  # What the configuration of the area itself grants: its owner, or an audience that is this role.
  defp area_grant(tree, id) do
    cond do
      find(tree.areas, id)["owner"] == tree.role.id -> "owner"
      audience(tree.areas, id) == tree.role.id -> "read"
      true -> nil
    end
  end

  defp template_grant(%{role: %Role{area_scope: nil}}, _id), do: nil
  defp template_grant(%{role: %Role{area_scope: :all, area_level: level}}, _id), do: level

  # internal and not restricted by hand, here or above
  defp template_grant(%{role: %Role{area_scope: :internal, area_level: level}} = tree, id) do
    if audience(tree.areas, id) == "internal" and
         tree.applied[id] not in ["invisible", "discoverable"],
       do: level
  end

  @doc "The row of `role` in the matrix: one entry per area, `level` nil where it has no access."
  @spec of_role(areas(), Role.t(), cells(), visibility()) :: [map()]
  def of_role(areas, %Role{} = role, cells, overrides) do
    tree = tree(areas, role, cells, overrides)

    for %{"id" => id} <- areas do
      granted = granted(tree, id)
      seen = described(areas, tree.applied, id)

      %{
        area: id,
        level: granted |> Map.values() |> highest(),
        granted_by:
          for(
            source <- [:area, :role, :template, :parent],
            granted[source],
            do: Atom.to_string(source)
          ),
        visibility: seen.visibility,
        every_person_reads: seen.every_person_reads,
        visibility_set: seen.set
      }
    end
  end

  @doc """
  The cells the roles add to the configuration (set by hand, given by a template or inherited by a sub-area),
  as `knowledge` reads them. What the area configuration grants is not here: `knowledge` reads it from the
  area. Archived roles give nothing.
  """
  @spec role_cells(areas(), [Role.t()], cells(), visibility()) :: [map()]
  def role_cells(areas, roles, cells, overrides) do
    applied = restricted(areas, overrides)

    for %Role{state: :active} = role <- roles,
        tree = %{areas: areas, role: role, cells: cells, own: overrides, applied: applied},
        %{"id" => id} <- areas,
        level <- [layer(tree, id, MapSet.new())],
        level != nil do
      %{"role" => role.id, "area" => id, "level" => level}
    end
  end

  @doc """
  Checks the changes an admin asks for on a role and answers what to store:
  `{:ok, %{cells: [{area_id, level | nil}], visibility: [{area_id, visibility | nil}]}}` (`nil` removes).

  `set` entries are `%{area, level, visibility}` (at least one of the two last), `unset` entries
  `%{area, what}` with `what` `"level"` (default) or `"visibility"`. What the configuration or the template
  grants cannot be lowered or removed here: that would be a denial.
  """
  @spec changes(areas(), Role.t(), cells(), visibility(), [map()], [map()]) ::
          {:ok, %{cells: [tuple()], visibility: [tuple()]}}
          | {:error, {:invalid_matrix, term()}}
  def changes(areas, %Role{} = role, cells, overrides, set, unset) do
    entries = set ++ unset

    with :ok <- known(areas, entries),
         :ok <- once(set, unset),
         {:ok, visibility} <- visibility_changes(set, unset),
         # a visibility of this same call already rules what a template grants
         next = Enum.reduce(visibility, overrides, &override/2),
         :ok <- no_wider_visibility(areas, next, visibility),
         {:ok, cell_changes} <- cell_changes(areas, role, cells, next, set, unset),
         :ok <- no_higher_than_parent(areas, role, cells, next, cell_changes),
         do: {:ok, %{cells: cell_changes, visibility: visibility}}
  end

  @doc """
  The visibility an owner or an admin asks for on one area, checked against the rule of RP14 (DS1,
  ADR-068): `{:ok, overrides}` as they would be, or `{:error, {:invalid_matrix, reason}}`. `value` is one
  of `invisible`, `discoverable` or `open`; `nil` removes what was set by hand. An unknown area and a
  value that is not one of the three are refused, and a sub-area may never be more open than its parent.
  """
  @spec visibility_change(areas(), visibility(), String.t(), String.t() | nil) ::
          {:ok, visibility()} | {:error, {:invalid_matrix, term()}}
  def visibility_change(areas, overrides, area_id, value) do
    with :ok <- known(areas, [%{area: area_id}]),
         :ok <- valid_visibility(area_id, value),
         next = override({area_id, value}, overrides),
         :ok <- no_wider_visibility(areas, next, [{area_id, value}]) do
      {:ok, next}
    end
  end

  defp valid_visibility(_area_id, nil), do: :ok
  defp valid_visibility(_area_id, value) when value in @visibilities, do: :ok
  defp valid_visibility(area_id, _value), do: invalid({:invalid_visibility, area_id})

  # RP14: what this call sets on a sub-area is checked against its parent as the call leaves it
  defp no_wider_visibility(areas, overrides, changes) do
    each(changes, fn
      {area, value} when value != nil ->
        with parent_id when is_binary(parent_id) <- parent(areas, area, MapSet.new()),
             above = visibility(areas, overrides, parent_id).visibility,
             true <- openness(value) > openness(above) do
          invalid({:visibility_above_parent, area, parent_id, above})
        else
          _ -> :ok
        end

      _ ->
        :ok
    end)
  end

  defp openness(value), do: Enum.find_index(@visibilities, &(&1 == value))

  defp no_higher_than_parent(areas, role, cells, overrides, changes) do
    next =
      Enum.reduce(changes, cells, fn
        {area, nil}, acc -> Map.delete(acc, {role.id, area})
        {area, level}, acc -> Map.put(acc, {role.id, area}, level)
      end)

    each(changes, fn
      {area, level} when level != nil -> under_parent(areas, role, next, overrides, area, level)
      _ -> :ok
    end)
  end

  # what the configuration or the template of the sub-area itself grants is not capped
  defp under_parent(areas, role, cells, overrides, area, level) do
    case parent(areas, area, MapSet.new()) do
      nil ->
        :ok

      parent_id ->
        tree = tree(areas, role, cells, overrides)
        ceiling = ceiling(tree, parent_id, MapSet.new([area]))
        own = [ceiling, area_grant(tree, area), template_grant(tree, area)]

        if rank(level) > rank(highest(own)),
          do: invalid({:above_parent, area, parent_id, ceiling}),
          else: :ok
    end
  end

  defp override({area, nil}, acc), do: Map.delete(acc, area)
  defp override({area, value}, acc), do: Map.put(acc, area, value)

  defp known(areas, entries) do
    ids = MapSet.new(areas, & &1["id"])

    case entries |> Enum.map(& &1[:area]) |> Enum.reject(&MapSet.member?(ids, &1)) do
      [] -> :ok
      unknown -> invalid({:unknown_area, Enum.uniq(unknown)})
    end
  end

  # one entry per area and kind of value in the whole call, so the result never depends on the order
  defp once(set, unset) do
    keys =
      Enum.flat_map(set, fn e ->
        for kind <- [:level, :visibility], e[kind], do: {e[:area], Atom.to_string(kind)}
      end) ++ Enum.map(unset, &{&1[:area], &1[:what] || "level"})

    case Enum.uniq(keys -- Enum.uniq(keys)) do
      [] -> :ok
      [{area, _} | _] -> invalid({:duplicate_entry, area})
    end
  end

  defp visibility_changes(set, unset) do
    with :ok <- each(set, &set_entry/1),
         :ok <- each(unset, &unset_entry/1) do
      {:ok,
       for(e <- set, e[:visibility], do: {e.area, e.visibility}) ++
         for(e <- unset, e[:what] == "visibility", do: {e.area, nil})}
    end
  end

  defp set_entry(entry) do
    cond do
      is_nil(entry[:level]) and is_nil(entry[:visibility]) ->
        invalid({:empty_entry, entry.area})

      entry[:level] && entry.level not in @levels ->
        invalid({:invalid_level, entry.area})

      entry[:visibility] && entry.visibility not in @visibilities ->
        invalid({:invalid_visibility, entry.area})

      true ->
        :ok
    end
  end

  defp unset_entry(entry) do
    if (entry[:what] || "level") in ["level", "visibility"],
      do: :ok,
      else: invalid({:invalid_what, entry.area})
  end

  defp each(entries, check) do
    Enum.reduce_while(entries, :ok, fn entry, :ok ->
      case check.(entry) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  defp cell_changes(areas, role, cells, overrides, set, unset) do
    wanted =
      for(e <- set, e[:level], do: {e.area, e.level}) ++
        for(e <- unset, (e[:what] || "level") == "level", do: {e.area, nil})

    Enum.reduce_while(wanted, {:ok, []}, fn {area_id, level}, {:ok, acc} ->
      area = Enum.find(areas, &(&1["id"] == area_id))
      # what it inherits is not a floor: a sub-area may go lower than its parent
      granted = areas |> grants(area, role, %{}, overrides) |> Map.delete(:parent)

      case below(granted, level, cells[{role.id, area_id}]) do
        nil -> {:cont, {:ok, acc ++ [{area_id, level}]}}
        {source, kept} -> {:halt, invalid({:granted, area_id, kept, source})}
      end
    end)
  end

  # Removing a cell that was never set, where something else grants, or setting less than it grants.
  defp below(granted, level, stored) do
    {source, kept} =
      Enum.max_by(granted, fn {_, l} -> rank(l) end, fn -> {nil, nil} end)

    cond do
      is_nil(kept) -> nil
      is_nil(level) and is_nil(stored) -> {source, kept}
      level && rank(level) < rank(kept) -> {source, kept}
      true -> nil
    end
  end

  defp invalid(reason), do: {:error, {:invalid_matrix, reason}}
end
