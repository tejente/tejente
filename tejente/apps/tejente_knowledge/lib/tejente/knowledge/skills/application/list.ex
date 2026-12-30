defmodule Tejente.Knowledge.Skills.Application.List do
  @moduledoc """
  skill list (SK6): the skills of the areas the actor sees, each with its latest `approved` version, its
  owner (the owner of the area now), its level and its audience. `cmd`: `area` (one area), `limit` (at most
  100, default 50), `cursor`, `agent` (`%{kind, has}`: what the calling agent is and has, SK28; else what it
  declared before, else nothing) and `archived: true`.

  An **archived** skill (SK26) is not listed: it is not offered. `archived: true` lists only the archived ones,
  and only to who can approve in their area. The `latest` of a skill is the greatest approved version the
  calling agent can take: a version that needs what the agent does not have is not offered (SK28). A deadline
  (SK27) is shown with a version of a required skill.

  A pending version is never offered: a skill shows no `latest` until one is approved. A skill with no
  approved version is listed only to who published one of its versions and to who can approve in the area,
  with the versions they may review in `awaiting`; to anyone else it does not exist. An area the actor
  cannot see lists nothing, and asking for it by name answers as if it did not exist.

  Returns `{:ok, %{skills, total, next_cursor}}`, ordered by area and name; the cursor holds the last
  `area/name` shown.

  The system skill (SS1) has no area: it is listed for every member unless `area` is given, and its archived
  form only to network admins (SS3).
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Skills.Application.Support
  alias Tejente.Knowledge.Skills.Domain.Skill

  @default_limit 50
  @max_limit 100

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd \\ %{}, opts \\ %{}),
    do: Context.run(fn -> Deps.reading(d, fn -> list(d, actor_id, cmd, opts) end) end)

  defp list(d, actor_id, cmd, opts) do
    actor = Context.resolve!(d, actor_id)
    limit = limit!(cmd[:limit])
    areas = areas!(d, actor, cmd[:area])
    from = cursor!(cmd[:cursor])

    archived? = cmd[:archived] == true
    agent = Support.agent(opts)

    skills =
      for skill <- candidates(d, areas, cmd[:area]),
          Skill.archived?(skill) == archived?,
          not archived? or Support.governs?(d, actor, skill),
          do: skill

    versions = versions(d, skills)
    profiles = Support.profiles!(d, d.scope, skills, actor, agent, cmd[:agent])

    shown =
      for skill <- skills,
          view =
            view(d, actor, skill, Map.get(versions, skill.id, []), Map.fetch!(profiles, skill.id)),
          do: {{skill.area, skill.name}, view}

    sorted =
      shown |> Enum.sort_by(&elem(&1, 0)) |> Enum.filter(&(is_nil(from) or elem(&1, 0) > from))

    {page, rest} = Enum.split(sorted, limit)

    result = %{
      skills: with_installs(d, actor, skills, Enum.map(page, &elem(&1, 1))),
      total: length(shown)
    }

    if rest == [],
      do: result,
      else: Map.put(result, :next_cursor, encode(elem(List.last(page), 0)))
  end

  # the skill of the network is of no area: asking for one area leaves it out
  defp candidates(d, areas, nil),
    do:
      d.skills.list(d.scope, %{areas: areas}) ++
        Enum.reject([d.skills.system(d.scope)], &is_nil/1)

  defp candidates(d, areas, _area), do: d.skills.list(d.scope, %{areas: areas})

  defp view(d, actor, skill, versions, profile) do
    readable = Enum.filter(versions, &(Support.public?(&1) or Support.reviewer?(d, actor, &1)))
    offered? = Enum.any?(versions, &Support.public?/1)

    if offered? or readable != [] do
      awaiting = for v <- readable, v.state == :pending, do: Support.version_view(v, skill)

      skill
      |> then(&Support.skill_view(d, &1, versions, profile))
      |> then(&if awaiting == [], do: &1, else: Map.put(&1, :awaiting, awaiting))
    end
  end

  defp versions(d, skills),
    do: d.skills.versions_of(d.scope, Enum.map(skills, & &1.id)) |> Enum.group_by(& &1.skill_id)

  # who governs a skill sees how many agents carry each of its versions: read at once for the page
  defp with_installs(d, actor, skills, views) do
    by_id = Map.new(skills, &{&1.id, &1})

    governed =
      for v <- views, Support.governs?(d, actor, by_id[v.id]), into: MapSet.new(), do: v.id

    installs =
      d.skills.installs_for(d.scope, MapSet.to_list(governed)) |> Enum.group_by(& &1.skill_id)

    for view <- views do
      if MapSet.member?(governed, view.id),
        do: Support.put_installs(view, Map.get(installs, view.id, [])),
        else: view
    end
  end

  # An area the actor does not see is no area: the same answer as for one that does not exist.
  defp areas!(d, actor, nil),
    do: for(a <- d.areas.tree(d.scope, nil), Context.can_see_area?(d, actor, a.id), do: a.id)

  defp areas!(d, actor, area) do
    if Context.can_see_area?(d, actor, area),
      do: [area],
      else: Context.fail!(:area_not_found, "Area #{area} not found")
  end

  defp limit!(nil), do: @default_limit
  defp limit!(n) when is_integer(n) and n >= 1 and n <= @max_limit, do: n
  defp limit!(_), do: Context.fail!(:invalid_input, "limit is between 1 and #{@max_limit}")

  defp cursor!(nil), do: nil

  defp cursor!(cursor) do
    with true <- is_binary(cursor),
         {:ok, bin} <- Base.url_decode64(cursor, padding: false),
         [area, name] <- String.split(bin, <<0>>, parts: 2) do
      {area, name}
    else
      _ -> Context.fail!(:invalid_cursor, "Unknown cursor: start again without one")
    end
  end

  defp encode({area, name}), do: Base.url_encode64(area <> <<0>> <> name, padding: false)
end
