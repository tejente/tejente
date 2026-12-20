defmodule TejenteWeb.Roles.Effective do
  @moduledoc """
  `role effective` (SPRINT-031): what an actor may do in each area and why, from the one calculation of
  `Tejente.Knowledge.Shared.Domain.EffectiveLevel` (SPRINT-029) over the role model of the network.

  It reads only: it writes no state and publishes no events. Authorization is at the edge for the key's
  capability; this module enforces who may ask (the admin of the network any member; a member only itself,
  an agent key also its own key) and never names an area an invisible area hides from a non-admin.
  """
  alias Tejente.Knowledge.Shared.Domain.{DomainError, EffectiveLevel}
  alias Tejente.Networks.Memberships.Domain.Membership
  alias Tejente.Networks.Roles.Domain.{Matrix, Role}
  alias TejenteWeb.Roles.Model

  @default_limit 20
  @max_limit 100
  @levels ~w(none read propose write decide owner)

  @doc """
  `input`: `actor_id` (member actor id, or the calling key's id; defaults to the caller's member), `area`
  (optional), `limit`, `cursor`. `caller` carries `member_id`, `key_id`, `key_kind` and `key_ceiling`
  (the key's ceiling from the edge, `nil` when it caps nothing).
  Returns `{:ok, %{subject, areas, total}}` (plus `next_cursor` when there are more areas), or
  `{:error, {:not_found, :member | :area, id}}`.
  """
  @spec run(map(), map(), map()) :: {:ok, map()} | {:error, term()}
  def run(snapshot, input, caller) do
    caller_member = member(snapshot, caller[:member_id])
    default_target = if caller[:key_kind] == :agent, do: caller[:key_id], else: caller[:member_id]
    target = input[:actor_id] || default_target
    key? = caller[:key_kind] == :agent and target == caller[:key_id]
    admin? = caller_member != nil and caller_member.admin

    with {:ok, limit} <- limit(input),
         true <- admin? or target in allowed_subjects(caller),
         {:ok, member} <- target_member(snapshot, caller, target, key?),
         {:ok, config} <- build_config(snapshot, member, key?, caller),
         actor = Map.fetch!(config.actors, member.actor_id),
         entries <- entries(snapshot, config, actor, member, key?),
         {:ok, entries} <- select_area(snapshot, entries, input[:area], admin?) do
      page(snapshot, {input, limit}, entries, admin?, target, member, key?, caller)
    else
      false -> {:error, {:not_found, :member, target}}
      {:error, _} = error -> error
    end
  end

  defp allowed_subjects(caller) do
    [caller[:member_id], if(caller[:key_kind] == :agent, do: caller[:key_id])]
  end

  defp target_member(snapshot, caller, _target, true),
    do: {:ok, member(snapshot, caller[:member_id])}

  defp target_member(snapshot, _caller, target, false) do
    case member(snapshot, target) do
      nil -> {:error, {:not_found, :member, target}}
      found -> {:ok, found}
    end
  end

  defp member(snapshot, id), do: Enum.find(snapshot.members, &(&1.actor_id == id))

  defp build_config(snapshot, member, key?, caller) do
    with {:ok, config} <- Model.config(snapshot) do
      ceiling = if key?, do: caller[:key_ceiling]

      config =
        if ceiling && member,
          do: %{config | key_ceilings: Map.put(config.key_ceilings, member.actor_id, ceiling)},
          else: config

      {:ok, config}
    end
  end

  defp entries(snapshot, config, actor, member, key?) do
    areas = Enum.sort_by(snapshot.areas, & &1["id"])
    area_configs = Map.new(config.areas, &{&1.id, &1})
    roles_by_id = Map.new(snapshot.roles, &{&1.id, &1})

    for raw_area <- areas,
        area = Map.get(area_configs, raw_area["id"]),
        area != nil,
        breakdown = EffectiveLevel.effective(config, actor, area),
        entry =
          entry(snapshot, config, raw_area, area, breakdown, member, roles_by_id, key?) do
      entry
    end
  end

  defp entry(snapshot, config, raw_area, area, breakdown, member, roles_by_id, key?) do
    visibility = Model.visibility(config, area)
    reasons = reasons(snapshot, raw_area, breakdown, member, roles_by_id)
    level = Model.level_name(breakdown.level)

    base = %{
      area: raw_area["id"],
      level: level,
      visibility: visibility,
      visible: breakdown.level != nil,
      explanation: explanation(raw_area, visibility, breakdown, reasons, member, snapshot, key?),
      reasons: reasons
    }

    if breakdown.key_limited do
      Map.put(base, :key_limit, %{
        person: Model.level_name(breakdown.person),
        ceiling: Model.level_name(breakdown.key),
        level: level
      })
    else
      base
    end
  end

  # A non-admin only sees the areas it can see: an invisible area is not named.
  defp select_area(_snapshot, entries, nil, _admin?), do: {:ok, entries}

  defp select_area(_snapshot, entries, area_id, admin?) do
    case Enum.find(entries, &(&1.area == area_id)) do
      nil ->
        {:error, {:not_found, :area, area_id}}

      entry ->
        if admin? or entry.visible,
          do: {:ok, [entry]},
          else: {:error, {:not_found, :area, area_id}}
    end
  end

  defp page(snapshot, {input, limit}, entries, admin?, target, member, key?, caller) do
    entries = if admin?, do: entries, else: Enum.filter(entries, & &1.visible)
    total = length(entries)
    {page, rest} = entries |> after_cursor(input[:cursor]) |> Enum.split(limit)

    subject = %{
      actor_id: target,
      kind: if(key?, do: "key", else: Atom.to_string(member.kind)),
      member: member.actor_id,
      admin: member.admin,
      roles:
        for role <- Membership.active_roles(member, snapshot.now) do
          %{role: role, until: Model.until(member, role)}
        end
    }

    result = %{subject: subject, areas: page, total: total}

    result =
      if key?,
        do: Map.put(result, :key, key_info(caller[:key_id], caller[:key_ceiling])),
        else: result

    {:ok, if(rest == [], do: result, else: Map.put(result, :next_cursor, List.last(page).area))}
  end

  defp key_info(key_id, nil), do: %{id: key_id, ceiling: nil}

  defp key_info(key_id, ceiling) do
    %{
      id: key_id,
      ceiling: Model.level_name(ceiling),
      explanation: "Its API key allows at most #{Model.level_name(ceiling)}."
    }
  end

  defp after_cursor(entries, nil), do: entries

  defp after_cursor(entries, cursor) do
    case Enum.split_while(entries, &(&1.area != cursor)) do
      {_, [_found | rest]} -> rest
      {all, []} -> all
    end
  end

  defp limit(input) do
    case input[:limit] || @default_limit do
      n when n in 1..@max_limit -> {:ok, n}
      _ -> {:error, DomainError.new(:invalid_input, "limit must be between 1 and #{@max_limit}")}
    end
  end

  # -- explanations -------------------------------------------------------------

  defp reasons(snapshot, raw_area, breakdown, member, roles_by_id) do
    top =
      for source <- breakdown.sources, source.kind in [:owner, :door] do
        top_reason(source, member, roles_by_id)
      end

    granted =
      for %{kind: :grant, grant: grant} = source <- breakdown.sources do
        compact(%{
          source: "grant",
          level: Model.level_name(source.level),
          grant: grant.id,
          request: grant.request,
          area: grant.area,
          granted_by: grant.granted_by,
          until: grant.until && DateTime.to_iso8601(grant.until)
        })
      end

    cells =
      breakdown.sources
      |> Enum.filter(&(&1.kind == :cell))
      |> Enum.map(& &1.role)
      |> Enum.uniq()
      |> Enum.flat_map(fn role_id ->
        case roles_by_id[role_id] do
          %Role{} = role -> role_reasons(snapshot, raw_area, member, role)
          _ -> []
        end
      end)

    (top ++ granted ++ cells)
    |> Enum.reject(&is_nil/1)
    |> Enum.sort_by(&level_rank(&1.level), :desc)
  end

  defp top_reason(%{kind: :owner, role: role, level: level}, member, roles_by_id) do
    base = %{source: "owner", role: role, level: Model.level_name(level)}
    base = maybe_role_name(base, role, roles_by_id)
    maybe_put_until(base, role, member)
  end

  defp top_reason(%{kind: :door, level: level, why: why, role: role}, member, roles_by_id) do
    base = %{source: "area", level: Model.level_name(level), why: Atom.to_string(why)}

    base =
      if why == :audience and role do
        base |> Map.put(:role, role) |> maybe_role_name(role, roles_by_id)
      else
        base
      end

    if why == :audience and role, do: maybe_put_until(base, role, member), else: base
  end

  defp maybe_role_name(map, role_id, roles_by_id) do
    case roles_by_id[role_id] do
      %Role{name: name} when is_binary(name) -> Map.put(map, :role_name, name)
      _ -> map
    end
  end

  defp maybe_put_until(map, role_id, member) do
    case Model.until(member, role_id) do
      nil -> map
      until -> Map.put(map, :until, until)
    end
  end

  defp role_reasons(snapshot, raw_area, member, role) do
    granted = Matrix.grants(snapshot.areas, raw_area, role, snapshot.cells, snapshot.visibility)
    active = Membership.active_roles(member, snapshot.now)
    until = if role.id in active, do: Model.until(member, role.id)
    base = %{role: role.id, role_name: role.name} |> compact()

    [
      reason(:role, granted, base, until, fn ->
        %{source: "cell", level: granted.role}
      end),
      reason(:parent, granted, base, until, fn ->
        %{source: "inherited", level: granted.parent, from: ancestor(snapshot, role.id, raw_area)}
      end),
      reason(:template, granted, base, until, fn ->
        %{source: "template", level: granted.template, template: role.template}
      end)
    ]
    |> Enum.reject(&is_nil/1)
  end

  defp reason(key, granted, base, until, build) do
    if Map.has_key?(granted, key) do
      built = build.()
      level = Model.level_name(built.level)

      built
      |> Map.delete(:level)
      |> Map.merge(base)
      |> Map.put(:level, level)
      |> put_until(until)
      |> compact()
    end
  end

  defp put_until(map, nil), do: map
  defp put_until(map, until), do: Map.put(map, :until, until)

  defp ancestor(snapshot, role_id, raw_area) do
    parent_id = raw_area["parent"]
    direct = Enum.find(snapshot.areas, &(&1["id"] == parent_id))
    find_ancestor(snapshot, role_id, direct, MapSet.new([raw_area["id"]])) || parent_id
  end

  defp find_ancestor(_snapshot, _role_id, nil, _seen), do: nil

  defp find_ancestor(snapshot, role_id, area, seen) do
    cond do
      MapSet.member?(seen, area["id"]) ->
        nil

      Map.has_key?(snapshot.cells, {role_id, area["id"]}) ->
        area["id"]

      true ->
        parent = Enum.find(snapshot.areas, &(&1["id"] == area["parent"]))
        find_ancestor(snapshot, role_id, parent, MapSet.put(seen, area["id"]))
    end
  end

  defp explanation(raw_area, visibility, breakdown, reasons, member, snapshot, key?) do
    area = raw_area["id"]

    base =
      if breakdown.level == nil do
        none_explanation(area, visibility, member, snapshot, raw_area)
      else
        phrases = reasons |> Enum.map(&reason_phrase(&1, area)) |> Enum.reject(&(&1 == ""))

        phrases =
          if phrases == [],
            do: ["#{verb(Model.level_name(breakdown.level))} in #{area}"],
            else: phrases

        phrases |> Enum.join("; ") |> capitalise()
      end

    base = if String.ends_with?(base, "."), do: base, else: "#{base}."

    base =
      if agent_decides?(member, breakdown.level),
        do: "#{base} Agents decide only by delegation.",
        else: base

    if key? and breakdown.key_limited do
      "#{base} Its API key limits it to #{Model.level_name(breakdown.level)}."
    else
      base
    end
  end

  defp agent_decides?(%Membership{kind: :agent}, level), do: level in [:decide, :owner]
  defp agent_decides?(_member, _level), do: false

  defp none_explanation(area, visibility, member, snapshot, raw_area) do
    case expired_notes(snapshot, raw_area, member) do
      [] ->
        "Does not see #{area} because none of their roles includes it and #{visibility_phrase(visibility)}"

      notes ->
        "Does not see #{area} because #{Enum.join(notes, "; ")} and no active role includes it"
    end
  end

  defp visibility_phrase("invisible"), do: "it is invisible"
  defp visibility_phrase("discoverable"), do: "it is discoverable"
  defp visibility_phrase("open"), do: "the area does not let this kind of actor in"
  defp visibility_phrase(other), do: "its visibility is #{other}"

  defp expired_notes(snapshot, raw_area, member) do
    active = Membership.active_roles(member, snapshot.now)
    roles_by_id = Map.new(snapshot.roles, &{&1.id, &1})

    for role_id <- member.roles,
        role_id not in active,
        role <- [roles_by_id[role_id]],
        role do
      granted = Matrix.grants(snapshot.areas, raw_area, role, snapshot.cells, snapshot.visibility)
      until = Model.until(member, role_id)

      if granted != %{} do
        "role #{label(role)} ended on #{until || "an unknown date"} and no longer applies"
      end
    end
    |> Enum.reject(&is_nil/1)
  end

  defp reason_phrase(%{source: "owner", role: role, role_name: name, until: until}, area) do
    "owns #{area} through role #{role_label(role, name)}#{ends(until)}"
  end

  defp reason_phrase(%{source: "grant", level: level, granted_by: by} = reason, area),
    do:
      "#{verb(level)} in #{area} by an access grant from #{by} " <>
        "(#{reason[:request]} on #{reason[:area]})#{ends(reason[:until])}"

  defp reason_phrase(%{source: "area", level: level, why: "open"}, area),
    do: "#{verb(level)} in #{area} because the area is open"

  defp reason_phrase(%{source: "area", level: level, why: "public"}, area),
    do: "#{verb(level)} in #{area} because the area is public"

  defp reason_phrase(%{source: "area", level: level, why: "internal"}, area),
    do: "#{verb(level)} in #{area} because the area is internal (persons only)"

  defp reason_phrase(%{source: "area", level: level, role: role} = reason, area) do
    "#{verb(level)} in #{area} because its audience is #{role_label(role, reason[:role_name])}#{ends(reason[:until])}"
  end

  defp reason_phrase(%{source: "cell", role: role, level: level} = reason, area),
    do:
      "#{verb(level)} in #{area} by role #{role_label(role, reason[:role_name])}#{ends(reason[:until])}"

  defp reason_phrase(%{source: "template", role: role, level: level} = reason, area) do
    "#{verb(level)} in #{area} by role #{role_label(role, reason[:role_name])} (template #{reason[:template]})#{ends(reason[:until])}"
  end

  defp reason_phrase(%{source: "inherited", role: role, level: level, from: from} = reason, area) do
    "#{verb(level)} in #{area} by role #{role_label(role, reason[:role_name])} inherited from #{from}#{ends(reason[:until])}"
  end

  defp reason_phrase(reason, area), do: "#{reason[:level]} in #{area} (#{reason[:source]})"

  defp ends(nil), do: ""
  defp ends(until), do: ", which ends on #{until}"

  defp role_label(role, nil), do: role
  defp role_label(role, name), do: "#{role} (#{name})"

  defp label(%Role{name: nil, id: id}), do: id
  defp label(%Role{name: name, id: id}), do: "#{id} (#{name})"

  defp level_rank(level), do: Enum.find_index(@levels, &(&1 == level)) || -1

  defp verb("read"), do: "reads"
  defp verb("propose"), do: "proposes"
  defp verb("write"), do: "writes"
  defp verb("decide"), do: "decides"
  defp verb("owner"), do: "owns"
  defp verb(level), do: level

  defp capitalise(""), do: ""
  defp capitalise(<<first::utf8, rest::binary>>), do: String.upcase(<<first::utf8>>) <> rest

  defp compact(map), do: map |> Enum.reject(fn {_k, v} -> is_nil(v) end) |> Map.new()
end
