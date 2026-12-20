defmodule Tejente.Knowledge.Skills.Application.Get do
  @moduledoc """
  skill get (SK6, SK7, SK8): one skill, by `id` or by `area` and `name`, with its owner, level, audience,
  latest approved version, the versions the reader may know of and their history. A skill of an area the
  actor cannot see, a missing one, and one with nothing approved that the actor does not review, are all
  `not_found`.

  With `version` it answers about that version. An approved one is shown (its package is delivered by
  `install`, not here). A **pending** one is the download for review (SK7): the package, in base64, with its
  sha256, only to who published it and to who can approve in the area, and every download is written in the
  history of the version with who, when and which key. A rejected version is shown to those two, without
  the package. Anyone else asking for a version that is not approved gets `not_found`.

  The package is read from the vault before the transaction that records the download (rule 8).

  An **archived** skill (SK26) is shown, marked `archived`, only to who can approve in its area, with every
  version and the history (archiving deletes nothing) and with nothing to follow; to anyone else it answers
  `skill_archived`. `agent` (`%{kind, has}`) says what the calling agent is and has, so `latest` is what it
  can take (SK28); each version states its `compatibility` and, for a required skill, its `deadline` (SK27).
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Skills.Application.Support
  alias Tejente.Knowledge.Skills.Domain.{Skill, SkillVersion, Tracking}

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, opts \\ %{}),
    do: Context.run(fn -> get(d, actor_id, cmd, opts) end)

  defp get(d, actor_id, cmd, opts) do
    actor = Context.resolve!(d, actor_id)
    skill = Support.visible_skill!(d, actor, cmd, d.scope)

    if Skill.archived?(skill) and not Support.governs?(d, actor, skill),
      do: Support.archived!(skill)

    versions = d.skills.versions(d.scope, skill.id)
    profile = Support.profile!(d, d.scope, skill, actor, Support.agent(opts), cmd[:agent])
    readable = Enum.filter(versions, &(Support.public?(&1) or Support.reviewer?(d, actor, &1)))

    # nothing approved and nothing of theirs to review: the skill is not there for them
    if readable == [], do: Context.fail!(:not_found, "Skill #{skill.name} not found")

    case cmd[:version] do
      nil -> skill_answer(d, actor, skill, versions, readable, profile)
      number -> version_answer(d, actor, skill, readable, number, opts)
    end
  end

  defp skill_answer(d, actor, skill, versions, readable, profile) do
    approver? = Support.governs?(d, actor, skill)
    reviewer? = approver? or Enum.any?(readable, &(not Support.public?(&1)))

    skill
    |> then(&Support.skill_view(d, &1, versions, profile))
    |> then(&Support.with_installs(d, actor, skill, &1))
    |> then(&if approver?, do: Map.merge(&1, tracking(d, skill, versions)), else: &1)
    |> Map.merge(%{
      versions: Enum.map(readable, &Support.version_view(&1, skill)),
      history: Support.history(readable, reviewer?)
    })
    |> then(&if(skill.history == [], do: &1, else: Map.put(&1, :skill_history, skill.history)))
  end

  # SK20, SK22: who is behind and who has nothing, only to who answers for the area and only when the
  # level asks for it. It marks; it never limits anyone.
  defp tracking(_d, %{level: :optional}, _versions), do: %{}

  # an archived skill is not followed: nobody is behind or missing (SK26)
  defp tracking(_d, %Skill{archived_at: at}, _versions) when at != nil, do: %{}

  defp tracking(d, skill, versions) do
    actors = Support.holders(d, skill)
    report = Tracking.report(skill, versions, d.skills.installs(d.scope, skill.id), actors)
    %{tracking: Map.take(report, [:behind, :missing, :deadline])}
  end

  defp version_answer(d, actor, skill, readable, number, opts) do
    version =
      Enum.find(readable, &(&1.version == number)) ||
        Context.fail!(:not_found, "Skill #{skill.name} has no version #{number}")

    base = Support.version_view(version, skill)

    shown =
      Map.merge(
        base,
        Context.compact(%{skill_id: skill.id, name: skill.name, area: Skill.public_area(skill)})
      )

    if SkillVersion.reviewable?(version),
      do: download(d, actor, skill, version, shown, opts),
      else:
        Map.put(shown, :history, Support.history([version], Support.reviewer?(d, actor, version)))
  end

  # SK7: the package of a pending version, to its reviewers, and the download in the history.
  defp download(d, actor, skill, version, shown, opts) do
    package = Support.package!(d, version)
    key = Map.get(opts, :key, "web")
    ctx = Context.new(d, actor)

    recorded =
      d.uow.in_area(d.scope, skill.area, fn tx ->
        current = d.skills.get_version(tx, version.id)
        updated = SkillVersion.downloaded_for_review(current, actor.id, Context.now(d), key)
        :ok = d.skills.save_version(tx, updated)

        area = Skill.public_area(skill)

        Context.emit(ctx, tx, "SkillVersionDownloaded", "skill:#{skill.id}", area, %{
          skill: skill.name,
          version: version.version,
          version_id: version.id
        })

        updated
      end)

    shown
    |> Map.put(:package, package)
    |> Map.put(:history, Support.history([recorded], true))
  end
end
