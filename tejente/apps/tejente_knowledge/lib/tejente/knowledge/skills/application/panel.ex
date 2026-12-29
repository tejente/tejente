defmodule Tejente.Knowledge.Skills.Application.Panel do
  @moduledoc """
  The panel of skills (SK29): what the web shows in its control room. Read-only, and it only shows what the
  actor may see.

  For **who can decide in an area** (the owner, or a delegate with `approve`) it shows, per skill of that area:
  the official version (what a stable agent is offered) and the beta one, the level, the deadline of a required
  skill, who carries each version, which agents are behind and by when they should have it, who has not
  installed it, and the versions waiting for approval; and the archived skills of the area. For **everyone
  else** it is the catalog: the skills of the areas they see with their official version and level, and nothing
  about who carries what, nobody's name, pending versions or archived skills. A skill of an area the actor does
  not see is not in the answer at all. The system skill (SS1) has no area: everybody sees it, and only network
  admins see its detail (SS3).

  Returns `{:ok, %{today, decides, skills, pending, archived}}`, `decides` being whether the actor decides in any area they see (an empty area still shows its empty states). Each skill carries `detail: true` when the actor decides
  in its area. `pending` lists the versions waiting to be approved and `archived` the skills put away. A late
  agent comes with its deadline and `overdue`, true from the day after it.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Skills.Application.Support
  alias Tejente.Knowledge.Skills.Domain.{Skill, SkillVersion, Tracking}

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, _cmd \\ %{}, _opts \\ %{}),
    do: Context.run(fn -> panel(d, actor_id) end)

  defp panel(d, actor_id) do
    actor = Context.resolve!(d, actor_id)
    today = d |> Context.now() |> DateTime.to_date()
    areas = for a <- d.areas.tree(d.scope, nil), Context.can_see_area?(d, actor, a.id), do: a.id

    system = d.skills.system(d.scope)

    skills = d.skills.list(d.scope, %{areas: areas}) ++ Enum.reject([system], &is_nil/1)
    governed = for s <- skills, Support.governs?(d, actor, s), do: s.id
    ids = Enum.map(skills, & &1.id)
    versions = d.scope |> d.skills.versions_of(ids) |> Enum.group_by(& &1.skill_id)
    installs = d.scope |> d.skills.installs_for(governed) |> Enum.group_by(& &1.skill_id)

    rows =
      for skill <- skills,
          row =
            row(
              d,
              skill,
              Map.get(versions, skill.id, []),
              carried(installs, governed, skill.id),
              today
            ),
          do: row

    %{
      today: today,
      decides:
        (system != nil and Support.admin?(actor)) or
          Enum.any?(areas, &Support.approver?(d, actor, &1)),
      skills: rows |> Enum.reject(& &1.archived) |> Enum.sort_by(&{&1.area, &1.name}),
      pending:
        rows |> Enum.flat_map(& &1.pending) |> Enum.sort_by(&{&1.area, &1.name, &1.version}),
      archived: rows |> Enum.filter(& &1.archived) |> Enum.sort_by(&{&1.area, &1.name})
    }
  end

  # A skill is in the catalog once somebody may install a version of it; one that still has versions waiting
  # only shows to who decides in its area. Archived ones are only for who decides.
  defp carried(installs, governed, id), do: id in governed && Map.get(installs, id, [])

  # `installs`: what agents carry of it, or false for who does not govern it
  defp row(d, skill, versions, false, _today) do
    if not Skill.archived?(skill) and Enum.any?(versions, &Support.public?/1),
      do: catalog(d, skill, versions)
  end

  defp row(d, skill, versions, installs, today),
    do: detail(d, skill, versions, installs, today)

  defp catalog(d, skill, versions) do
    skill
    |> then(&Support.skill_view(d, &1, versions))
    |> Map.merge(%{detail: false, archived: false, pending: []})
    |> with_defaults()
  end

  defp detail(d, skill, versions, installs, today) do
    actors = Support.holders(d, skill)
    archived? = Skill.archived?(skill)
    report = Tracking.report(skill, versions, installs, actors)

    view =
      skill
      |> then(&Support.skill_view(d, &1, versions))
      |> Map.merge(%{
        detail: true,
        archived: archived?,
        archived_at: skill.archived_at,
        archived_by: skill.archived_by,
        archive_reason: skill.archive_reason,
        versions: length(versions),
        pending: for(v <- versions, v.state == :pending, do: pending_view(skill, v))
      })

    if archived? do
      # an archived skill is not followed: no carriers to chase, nobody behind
      with_defaults(view)
    else
      view
      |> Map.merge(%{
        carriers: carriers(installs, versions),
        behind: for(b <- report.behind, do: Map.put(b, :overdue, overdue?(b.due, today))),
        missing: if(skill.level == :optional, do: [], else: report.missing),
        deadline: report.deadline,
        overdue: overdue?(report.deadline, today)
      })
      |> with_defaults()
    end
  end

  defp pending_view(skill, v),
    do:
      Map.merge(
        %{
          skill_id: skill.id,
          name: skill.name,
          area: Skill.public_area(skill),
          skill_archived: Skill.archived?(skill)
        },
        Support.version_view(v, skill)
      )

  defp with_defaults(view) do
    Map.merge(
      %{
        area: nil,
        latest: nil,
        beta: nil,
        carriers: [],
        behind: [],
        missing: [],
        deadline: nil,
        overdue: false,
        archived_at: nil,
        archived_by: nil,
        archive_reason: nil,
        versions: nil
      },
      view
    )
  end

  # the agents on each version, newest first; a person with two agents appears twice, told apart by agent
  defp carriers(installs, versions) do
    states = Map.new(versions, &{&1.version, &1.state})

    installs
    |> Enum.filter(& &1.version)
    |> Enum.group_by(& &1.version)
    |> Enum.map(fn {version, list} ->
      %{
        version: version,
        retired: states[version] == :retired,
        agents: for(i <- list, do: %{actor: i.actor, agent: i.key_name, channel: i.channel})
      }
    end)
    |> Enum.sort_by(&version_key(&1.version), {:desc, Version})
  end

  defp version_key(number) do
    {:ok, parsed} = SkillVersion.parse(number)
    parsed
  end

  defp overdue?(nil, _today), do: false
  defp overdue?(deadline, today), do: Date.compare(today, deadline) == :gt
end
