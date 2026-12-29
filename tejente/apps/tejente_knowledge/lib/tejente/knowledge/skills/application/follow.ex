defmodule Tejente.Knowledge.Skills.Application.Follow do
  @moduledoc """
  skill_follow (SK20, SK21): background process. The consequences of a skill's `level`, as notices:

  - `optional`: nobody is told.
  - `recommended`: each person it applies to with no agent carrying it is told, once per skill and version.
  - `required`: the same, and the owner of the area is told **once per skill and version**, with how many
    people have not installed it and how many agents are behind. Never one notice per agent or per pass.

  An **archived** skill (SK26) is not followed at all: nobody is told, and the reminders it had queued and not yet
  delivered were withdrawn when it was archived, so none is left pointing at a skill that is not offered. When it
  is reactivated the reminders start again, once more per skill and version. A **deadline** (SK27) on a required
  version is cited in every notice; the owner gets one more, once, the day after it passes while somebody is
  still missing or behind.

  Only the people the skill applies to (its `audience`) and who see the area count. «Required» is shown and
  followed, never enforced: nothing here, nor anywhere else, limits or blocks anybody for lacking a skill.

  Each notice is remembered in the idempotency store (`skill_follow:<skill>:<version>:<who>`), so a pass that
  repeats tells nobody again, and a new approved version is a new reminder. Safe to re-run: each skill is
  re-checked in its own transaction. Returns `{:ok, %{notified: [%{skill, version, people, owner}]}}`.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Skills.Domain.{Skill, SkillVersion, Tracking}

  @spec run(Deps.t(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, _opts \\ %{}), do: Context.run(fn -> sweep(d) end)

  defp sweep(d) do
    {d, skills} = Deps.deciding(d, &with_news/1)
    %{notified: Enum.flat_map(skills, &follow(d, &1))}
  end

  defp with_news(d) do
    for s <- d.skills.list(d.scope, %{areas: nil}),
        # the skill of the network has no level: nobody is told about it (SS5)
        not Skill.system?(s),
        s.level != :optional,
        not Skill.archived?(s),
        d.uow.in_area(d.scope, s.area, &news(d, &1, s)) != nil,
        do: s
  end

  # looked for again under the lock of its area: what another pass told meanwhile is not told twice
  defp follow(d, skill) do
    ctx = Context.new(d, Context.scheduler())

    d.uow.in_area(d.scope, skill.area, fn tx ->
      case news(d, tx, skill) do
        nil -> []
        news -> tell(d, ctx, tx, news)
      end
    end)
  end

  # what there is to tell about a skill, or nil
  defp news(d, tx, skill) do
    current = d.skills.get(tx, skill.id)
    versions = d.skills.versions(tx, skill.id)

    case current && not Skill.archived?(current) && offered(versions) do
      version when is_struct(version) -> news(d, tx, current, version, versions)
      _nothing_to_install -> nil
    end
  end

  # what there is to install: the stable offer, or the beta one when that is all there is
  defp offered(versions),
    do:
      SkillVersion.latest_approved(versions, :stable) ||
        SkillVersion.latest_approved(versions, :beta)

  defp news(d, tx, skill, version, versions) do
    actors = for a <- d.access.actors(d.scope), Context.can_see_area?(d, a, skill.area), do: a
    report = Tracking.report(skill, versions, d.skills.installs(tx, skill.id), actors)
    people = Enum.reject(report.missing, &told?(d, tx, person_key(skill, version, &1)))
    {owner?, due?} = owner_news(d, tx, skill, version, report)

    if people != [] or owner? or due?,
      do: %{
        skill: skill,
        version: version,
        report: report,
        people: people,
        owner?: owner?,
        due?: due?
      }
  end

  defp tell(d, ctx, tx, news) do
    %{skill: skill, version: version, report: report, people: people} = news
    ev = emit(ctx, tx, skill, version, report, people)
    Enum.each(people, &tell_person(d, ctx, tx, skill, version, ev, &1))
    if news.owner?, do: tell_owner(d, ctx, tx, skill, version, ev, report)
    if news.due?, do: tell_overdue(d, ctx, tx, skill, version, ev, report)

    [
      %{
        skill: skill.id,
        version: version.version,
        people: people,
        owner: news.owner? or news.due?
      }
    ]
  end

  # What the owner of a required skill is told: the notice of the version (once) and, when its deadline has
  # passed with somebody still late, one more (once). Both only while somebody is missing or behind.
  defp owner_news(d, tx, %{level: :required} = skill, version, report) do
    if report.missing != [] or report.behind != [] do
      first? = not told?(d, tx, owner_key(skill, version))
      due? = not first? and overdue?(d, version) and not told?(d, tx, due_key(skill, version))
      {first?, due?}
    else
      {false, false}
    end
  end

  defp owner_news(_d, _tx, _skill, _version, _report), do: {false, false}

  defp overdue?(d, version),
    do: SkillVersion.overdue?(version, d |> Context.now() |> DateTime.to_date())

  defp told?(d, tx, key), do: d.idempotency.get(tx, key) != nil

  # an archive that was undone starts the reminders again: each time it was archived is a new epoch
  defp epoch(skill) do
    case Enum.count(skill.history, &(&1.kind == :archived)) do
      0 -> ""
      n -> ":e#{n}"
    end
  end

  defp person_key(skill, version, person),
    do: "skill_follow:#{skill.id}:#{version.id}:#{person}#{epoch(skill)}"

  defp owner_key(skill, version),
    do: "skill_follow_owner:#{skill.id}:#{version.id}#{epoch(skill)}"

  defp due_key(skill, version), do: "skill_follow_due:#{skill.id}:#{version.id}#{epoch(skill)}"

  defp deadline_text(%{deadline: nil}), do: ""

  defp deadline_text(%{deadline: deadline}),
    do: " Deadline: #{Date.to_iso8601(deadline)} (it points, nothing is blocked)."

  defp emit(ctx, tx, skill, version, report, people) do
    Context.emit(ctx, tx, "SkillFollowUp", "skill:#{skill.id}", skill.area, %{
      skill: skill.name,
      version: version.version,
      level: skill.level,
      missing: length(report.missing),
      behind: length(report.behind),
      told: people
    })
  end

  defp tell_person(d, ctx, tx, skill, version, ev, person) do
    Context.notify(
      ctx,
      tx,
      person,
      ev,
      "The skill #{skill.name} (#{skill.level}) of area #{skill.area} is available in version #{version.version} " <>
        "and you do not have it: ask your agent to install it (skill install, area #{skill.area}, name #{skill.name}). " <>
        "Nothing is blocked if you do not." <>
        if(skill.level == :required, do: deadline_text(version), else: "")
    )

    :ok = d.idempotency.save(tx, person_key(skill, version, person), %{at: Context.now(d)})
  end

  defp tell_owner(d, ctx, tx, skill, version, ev, report) do
    area = Context.must_area(d, skill.area)

    Context.notify(
      ctx,
      tx,
      area.owner,
      ev,
      "The required skill #{skill.name} #{version.version} in #{skill.area}: " <>
        "#{length(report.missing)} people have not installed it and #{length(report.behind)} agents are behind." <>
        deadline_text(version) <> " See skill get for who."
    )

    :ok = d.idempotency.save(tx, owner_key(skill, version), %{at: Context.now(d)})
  end

  # the day after the deadline, once: who is still late
  defp tell_overdue(d, ctx, tx, skill, version, ev, report) do
    area = Context.must_area(d, skill.area)

    Context.notify(
      ctx,
      tx,
      area.owner,
      ev,
      "The deadline of the required skill #{skill.name} #{version.version} in #{skill.area} has passed" <>
        " (#{Date.to_iso8601(version.deadline)}): #{length(report.missing)} people still have not installed it " <>
        "and #{length(report.behind)} agents are still behind. Nothing is blocked. See skill get for who."
    )

    :ok = d.idempotency.save(tx, due_key(skill, version), %{at: Context.now(d)})
  end
end
