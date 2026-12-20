defmodule Tejente.Knowledge.Skills.Application.Publish do
  @moduledoc """
  skill publish (SK3, SK4, SK8–SK10): a new version of a skill, as a proposal. It is `pending` and never
  active: the owner of the area approves it with `decide`. `cmd`: `request_id`, `area`, `name` (the skill),
  `version` (semantic, greater than every one published before), `notes`, exactly one of `file`
  (`%{content, name, media_type}`) or `text`, `confirm` (must be `true`), and `level` and `audience`
  (`%{roles, people}`), which only who can approve in the area may give, and `compatibility` (`%{agents,
  requires}`, SK28): the kinds of agent the version is for and what an agent must have to take it. A skill
  that is archived takes no new version (SK26): its owner reactivates it first. The name of the system skill
  is refused in every area (SS4).

  `confirm: true` says the person confirmed the sending in their agent: that is the acceptance of the scripts
  the package may carry, and nothing reviews the code. The package is kept in custody (`Deposit`), restricted
  to the publisher, before the transaction of the skill: the vault is never called with locks held.
  `opts`: `key`, `key_id` of the calling API key.

  Returns `{:ok, %{skill_id, version_id, name, version, state, sha256, document_id, area}}`.
  """
  alias Tejente.Knowledge.Documents.Application.Deposit
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Skills.Application.Support
  alias Tejente.Knowledge.Skills.Domain.{Skill, SkillVersion}

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, opts \\ %{}),
    do: Context.run(fn -> publish(d, actor_id, cmd, opts) end)

  defp publish(d, actor_id, cmd, opts) do
    key = Context.idempotency_key("skill_publish", cmd.request_id)

    case d.idempotency.get(d.scope, key) do
      nil -> publish_new(d, actor_id, cmd, opts, key)
      previous -> previous
    end
  end

  defp publish_new(d, actor_id, cmd, opts, key) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    confirmed!(cmd[:confirm])

    if !cmd[:area] or !Context.can_see_area?(d, actor, cmd.area),
      do: Context.fail!(:area_not_found, "Area #{cmd[:area]} not found")

    area = Context.must_area(d, cmd.area)
    :ok = Context.writable_area!(d, area)
    :ok = Context.require_level!(d, actor, area.id, :propose)

    name = name!(cmd[:name])
    :ok = not_system!(d, name)
    version = version!(cmd[:version])
    notes = Support.notes!(cmd[:notes])
    :ok = Support.forbidden!(d, area, notes)
    definition = definition!(d, actor, area, cmd)
    file = package!(cmd)

    # refused before anything is stored: a version that cannot enter leaves no document behind
    :ok = newer!(version, d.skills.find(d.scope, area.id, name), d, d.scope)
    :ok = active!(d.skills.find(d.scope, area.id, name))

    compatibility = Context.ok!(SkillVersion.compatibility(cmd[:compatibility]))
    deposit = deposit!(d, actor, area, cmd, file, name, version, opts)
    ctx = Context.new(d, actor)

    d.uow.in_area(d.scope, area.id, fn tx ->
      existing = d.skills.find(tx, area.id, name)
      :ok = active!(existing)
      :ok = newer!(version, existing, d, tx)
      skill = skill_for(d, actor, area, existing, name, definition)

      published =
        Context.ok!(
          SkillVersion.publish(%{
            id: Context.next_id(d, "skillv"),
            skill_id: skill.id,
            area: area.id,
            version: version,
            notes: notes,
            compatibility: compatibility,
            package: %{
              document_id: deposit.document_id,
              document_version: deposit.version,
              name: file.name,
              media_type: file.media_type,
              size: byte_size(file.content),
              sha256: deposit.sha256
            },
            by: actor.id,
            at: Context.now(d)
          })
        )

      :ok = d.skills.save(tx, skill)
      :ok = d.skills.save_version(tx, published)

      ev =
        Context.emit(ctx, tx, "SkillVersionPublished", "skill:#{skill.id}", area.id, %{
          skill: skill.name,
          version: version,
          version_id: published.id
        })

      Context.notify(
        ctx,
        tx,
        area.owner,
        ev,
        "New skill version to review in #{area.id}: #{skill.name} #{version} (#{published.id})"
      )

      result = %{
        skill_id: skill.id,
        version_id: published.id,
        name: skill.name,
        area: area.id,
        version: version,
        state: published.state,
        sha256: deposit.sha256,
        document_id: deposit.document_id
      }

      :ok = d.idempotency.save(tx, key, result)
      result
    end)
  end

  defp confirmed!(true), do: :ok

  defp confirmed!(_other) do
    Context.fail!(
      :confirmation_required,
      "publish needs confirm: true. Ask the person to confirm sending this skill (its scripts run on " <>
        "the computers of whoever installs it); their confirmation is the acceptance, nothing else reviews the code"
    )
  end

  defp name!(name) do
    if Skill.valid_name?(name),
      do: name,
      else:
        Context.fail!(
          :invalid_input,
          "name is a slug of 2 to 64 characters: lowercase letters, digits and hyphens, e.g. review-plans"
        )
  end

  # SS4: the skill of the network is not published into, and no area skill takes its name
  defp not_system!(d, name) do
    case d.skills.system(d.scope) do
      %{name: ^name} ->
        Context.fail!(
          :system_skill,
          "#{name} is the skill of the network: publish cannot create it or add a version to it. Use another name"
        )

      _ ->
        :ok
    end
  end

  defp version!(version) do
    _ = Context.ok!(SkillVersion.parse(version))
    version
  end

  defp active!(nil), do: :ok
  defp active!(skill), do: if(Skill.archived?(skill), do: Support.archived!(skill), else: :ok)

  defp newer!(_version, nil, _d, _reader), do: :ok

  defp newer!(version, skill, d, reader) do
    case SkillVersion.check_newer(version, d.skills.versions(reader, skill.id)) do
      :ok -> :ok
      {:error, error} -> raise error
    end
  end

  # What the owner defines: nothing from who cannot approve in the area.
  defp definition!(d, actor, area, cmd) do
    given = Map.take(cmd, [:level, :audience])

    cond do
      given == %{} ->
        %{}

      not Support.approver?(d, actor, area.id) ->
        Context.fail!(
          :forbidden,
          "level and audience are defined by the owner of area #{area.id}: publish without them"
        )

      true ->
        Support.definition!(d, given)
    end
  end

  defp skill_for(d, actor, area, nil, name, definition) do
    Context.ok!(
      Skill.create(
        Map.merge(definition, %{
          id: Context.next_id(d, "skill"),
          area: area.id,
          name: name,
          by: actor.id,
          at: Context.now(d)
        })
      )
    )
  end

  defp skill_for(_d, _actor, _area, skill, _name, definition) when definition == %{}, do: skill

  defp skill_for(_d, _actor, _area, skill, _name, definition),
    do: Context.ok!(Skill.define(skill, definition))

  # Custody takes a file; a text is the SKILL.md of a skill that is only that.
  defp package!(cmd) do
    case {cmd[:file], cmd[:text]} do
      {%{content: content} = file, nil} when is_binary(content) and content != "" ->
        %{
          content: content,
          name: file[:name] || "skill.zip",
          media_type: file[:media_type] || "application/octet-stream"
        }

      {nil, text} when is_binary(text) and text != "" ->
        %{content: text, name: "SKILL.md", media_type: "text/markdown"}

      _ ->
        Context.fail!(
          :content_required,
          "publish needs the package: send file (name, mediaType, content in base64) or text"
        )
    end
  end

  defp deposit!(d, actor, area, cmd, file, name, version, opts) do
    base = %{
      request_id: "skill:#{cmd.request_id}",
      area: area.id,
      title: "Skill #{name} #{version}",
      tags: ["skill"],
      # restricted: custody shows it to the publisher and the owner only, not to the whole area
      share_with: [actor.id]
    }

    Context.ok!(
      Deposit.run(d, actor.id, Map.put(base, :file, file), Map.take(opts, [:key, :key_id]))
    )
  end
end
