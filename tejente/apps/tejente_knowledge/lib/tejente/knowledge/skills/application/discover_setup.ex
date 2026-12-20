defmodule Tejente.Knowledge.Skills.Application.DiscoverSetup do
  @moduledoc """
  SS19, SS20 (ADR-086): what `whoami` tells an agent of the network skill. Read only and cheap: a few reads,
  no transaction. `opts`: `key`, `key_id` of the calling agent; `important?` (which cores reopen a refusal,
  default `NetworkSkill.important?/1`).

  Returns `{:ok, nil}` when there is nothing to say (no skill, archived, no version offered, or the person
  said no and no important core came since), else `{:ok, %{name, latest_version, carried_version,
  instruction}}`: `carried_version` only when the agent reported one, `instruction` only when it carries none,
  an older one or a retired one. It suggests, never orders.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Skills.Application.Support
  alias Tejente.Knowledge.Skills.Domain.{NetworkSkill, Skill, SkillInstall, Tracking}

  @spec run(Deps.t(), String.t(), map()) :: {:ok, map() | nil} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, opts \\ %{}),
    do: Context.run(fn -> discover(d, actor_id, opts) end)

  defp discover(d, actor_id, opts) do
    actor = Context.resolve!(d, actor_id)
    agent = Support.agent(opts)

    with %Skill{} = skill <- d.skills.system(d.scope),
         false <- Skill.archived?(skill),
         install = Support.install_of(d, d.scope, skill, actor, agent),
         versions = d.skills.versions(d.scope, skill.id),
         %{} = offered <- Tracking.offered(versions, install),
         false <- silenced?(d, skill, actor, agent, offered, opts) do
      state(skill, install, versions, offered)
    else
      _ -> nil
    end
  end

  defp silenced?(d, skill, actor, agent, offered, opts) do
    case d.skills.get_refusal(d.scope, skill.id, actor.id, agent.id) do
      nil ->
        false

      %{core: refused} ->
        important? = Map.get(opts, :important?, &NetworkSkill.important?/1)
        not NetworkSkill.reoffer?(refused, Map.get(offered.package, :core, 0), important?)
    end
  end

  defp state(skill, %SkillInstall{} = install, versions, offered) do
    standing = Tracking.standing(install, versions)

    Context.compact(%{
      name: skill.name,
      latest_version: offered.version,
      carried_version: install.version,
      instruction: instruction(standing, skill.name, install.version, offered.version)
    })
  end

  defp instruction(:current, _name, _carried, _latest), do: nil

  defp instruction(:none, name, _carried, latest),
    do: ask("You have not reported the network skill #{name} (#{latest}).")

  defp instruction(:behind, name, carried, latest),
    do: ask("You carry #{carried} of the network skill #{name} and #{latest} is offered.")

  defp instruction(:retired, name, carried, latest),
    do:
      ask(
        "The version #{carried} of the network skill #{name} was retired: #{latest} is offered."
      )

  defp ask(fact),
    do:
      fact <>
        " Ask your person before calling skill setup; if they say no, call skill setup with declined: true."
end
