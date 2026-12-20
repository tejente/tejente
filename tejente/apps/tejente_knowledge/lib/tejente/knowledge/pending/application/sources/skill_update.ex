defmodule Tejente.Knowledge.Pending.Application.Sources.SkillUpdate do
  @moduledoc """
  PN19: the skills of the library this key reported installed in a version older than the one its channel
  offers it now, or in a retired one while another is offered (`Tracking`, as the panel of the library counts
  delays). The update notice the network sent this agent about the skill (SK18), while not acknowledged, is
  the same matter (PN6): the item covers it. The network skill has no area and every member sees it (SS21);
  no version of it sends notices.
  """
  @behaviour Tejente.Knowledge.Pending.Application.PendingSource

  alias Tejente.Knowledge.Handoffs.Application.Support, as: HandoffSupport
  alias Tejente.Knowledge.Pending.Application.{PendingSource, Query}
  alias Tejente.Knowledge.Pending.Application.Sources.Handoff
  alias Tejente.Knowledge.Pending.Domain.Item
  alias Tejente.Knowledge.Skills.Domain.{Skill, Tracking}

  @impl true
  def type, do: :skill_update

  @impl true
  def permission, do: "knowledge.skill.read"

  # `SkillAgentDeclared` is not a domain event: what an agent says it is may change what it is offered, and
  # `report` and `install` leave it in the queue of the trays (PN20).
  @impl true
  def events,
    do:
      ~w(SkillInstalled SkillAgentDeclared SkillVersionApproved SkillVersionRetired SkillArchived
         SkillReactivated) ++ Handoff.events()

  @impl true
  def items(d, q, only) do
    case delayed(d, q, only) do
      [] ->
        []

      # the handoffs are read only when there is something they could be the same matter as
      delayed ->
        notices = notices(d, q, only)
        Enum.map(delayed, &item(&1, notices))
    end
  end

  defp delayed(d, q, only) do
    for install <- installs(d, q, only),
        install.version != nil,
        skill = d.skills.get(d.scope, install.skill_id),
        skill != nil and not Skill.archived?(skill),
        Skill.system?(skill) or skill.area in q.areas,
        offered = late(d, skill, install),
        do: {skill, install, offered}
  end

  defp item({skill, install, offered}, notices),
    do: %Item{
      type: :skill_update,
      id: skill.id,
      area: Skill.public_area(skill),
      since: offered.decided_at,
      urgency: :normal,
      variant: {install.version, offered.version},
      covers: Enum.map(Map.get(notices, skill.id, []), &{:handoff, &1.id}),
      raw: {skill, install, offered}
    }

  defp installs(d, q, only) do
    mine = d.skills.installs_of(d.scope, q.actor.id, q.key.id)

    if only == :all do
      mine
    else
      wanted = MapSet.new(only, & &1.id)
      Enum.filter(mine, &MapSet.member?(wanted, &1.skill_id))
    end
  end

  # What the agent is offered when what it carries is behind it, else nil.
  defp late(d, skill, install) do
    versions = d.skills.versions(d.scope, skill.id)

    with standing when standing in [:behind, :retired] <- Tracking.standing(install, versions),
         %{id: id} = offered when id != install.version_id <- Tracking.offered(versions, install) do
      offered
    else
      _ -> nil
    end
  end

  # `%{skill_id => [handoff]}`: the notices of the network about a skill that wait for this key.
  defp notices(d, q, only) do
    if Query.may?(q, Handoff.permission()) do
      system = HandoffSupport.system_id()

      waiting =
        for {%{sender: ^system, anchor: %{type: :skill, id: id}} = h, _area} <-
              Handoff.waiting(d, q, handoffs(d, only)),
            do: {id, h}

      Enum.group_by(waiting, &elem(&1, 0), &elem(&1, 1))
    else
      %{}
    end
  end

  defp handoffs(d, :all), do: d.handoffs.list(d.scope)

  defp handoffs(d, items),
    do: Handoff.fetch(d, for(%{covers: covers} <- items, {:handoff, id} <- covers, do: id))

  @impl true
  def present(_d, _q, items) do
    for %{raw: {skill, install, offered}} = item <- items do
      %{
        item
        | summary:
            PendingSource.line(
              "Skill #{skill.name}: you have #{install.version}, #{offered.version} is approved"
            ),
          view: %{
            label: :skill_update,
            text: skill.name,
            from: install.version,
            to: offered.version,
            open: {:skill, skill.id}
          },
          closes_with:
            PendingSource.closes(
              "skill",
              "install",
              %{"id" => skill.id, "channel" => to_string(install.channel)},
              [],
              %{then: %{tool: "skill", action: "report", version: offered.version}}
            )
      }
    end
  end
end
