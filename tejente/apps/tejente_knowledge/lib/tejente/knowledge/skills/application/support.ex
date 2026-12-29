defmodule Tejente.Knowledge.Skills.Application.Support do
  @moduledoc false
  # What the use cases of the skill library share (ADR-058): who sees a skill, who may review a version
  # that is not approved, and the shape a skill and its versions are shown in.
  alias Tejente.Knowledge.Documents.Domain.Document
  alias Tejente.Knowledge.Shared.Application.{Context, Deps, VaultRead}
  alias Tejente.Knowledge.Shared.Domain.{TargetKind, VaultReadError}
  alias Tejente.Knowledge.Skills.Domain.{AgentProfile, Skill, SkillInstall, SkillVersion}

  @max_notes 2000

  @doc "Whether the actor may approve in the area: the owner, or a delegate with that action."
  def approver?(%Deps{} = d, actor, area),
    do: d.access.can_decide?(d.scope, actor, area, "approve")

  @doc """
  Whether the actor may see a version that is not approved (SK7): who published it and who can approve in
  its area. Nobody else, whatever they see of the area.
  """
  def reviewer?(%Deps{} = d, actor, %SkillVersion{} = version) do
    version.publisher == actor.id or
      if version.area == Skill.network_area(),
        do: admin?(actor),
        else: approver?(d, actor, version.area)
  end

  @doc "Whether the actor is an administrator of the network (the membership flag, ADR-083)."
  def admin?(actor), do: Map.get(actor, :admin, false) == true

  @doc """
  Whether the actor governs the skill: who can approve in its area, and for the system skill, which has
  none, only a network admin (SS3).
  """
  def governs?(%Deps{} = d, actor, %Skill{} = skill) do
    if Skill.system?(skill), do: admin?(actor), else: approver?(d, actor, skill.area)
  end

  @doc "`:ok` when the actor may retire, archive or reactivate the skill; `forbidden` otherwise."
  def govern!(%Deps{} = d, actor, %Skill{} = skill) do
    cond do
      not Skill.system?(skill) ->
        Context.authorize(d, actor, skill.area, "approve")

      admin?(actor) ->
        :ok

      true ->
        Context.fail!(
          :forbidden,
          "Only an administrator of the network governs skill #{skill.name}"
        )
    end
  end

  @doc "Whether the actor sees the skill: every member the system one, the others whoever sees their area."
  def visible?(%Deps{} = d, actor, %Skill{} = skill),
    do: Skill.system?(skill) or Context.can_see_area?(d, actor, skill.area)

  @doc "The actors the skill is for, before its audience: those who see it."
  def holders(%Deps{} = d, %Skill{} = skill),
    do: for(a <- d.access.actors(d.scope), visible?(d, a, skill), do: a)

  @doc """
  The skill, if the actor sees it (its area, or the system skill); `not_found` for a missing one and a hidden
  one alike.
  """
  def visible_skill!(%Deps{} = d, actor, cmd, reader) do
    skill = find(d, cmd, reader)

    if skill && visible?(d, actor, skill),
      do: skill,
      else: Context.fail!(:not_found, "Skill #{label(cmd)} not found")
  end

  @doc """
  Like `visible_skill!`, and refuses an archived skill (SK26): it is no longer offered, followed or changed,
  so an agent that asks for it is told why instead of finding nothing. Reactivating brings it back.
  """
  def active_skill!(%Deps{} = d, actor, cmd, reader) do
    skill = visible_skill!(d, actor, cmd, reader)

    if Skill.archived?(skill),
      do: archived!(skill),
      else: skill
  end

  def archived!(%Skill{} = skill) do
    Context.fail!(
      :skill_archived,
      "Skill #{skill.name} is archived: it is not offered or followed. Its owner can reactivate it"
    )
  end

  @doc """
  What the agent is: the profile it declared in this call, else the one it declared before for this skill
  (`report` and `install` keep it), else an agent that declares nothing and has nothing (SK28).
  """
  def profile!(%Deps{} = d, reader, skill, actor, agent, declared) do
    case declared do
      nil ->
        case d.skills.get_install(reader, skill.id, actor.id, agent.id) do
          %SkillInstall{} = install -> SkillInstall.profile_of(install)
          nil -> %AgentProfile{}
        end

      given ->
        Context.ok!(AgentProfile.parse(given))
    end
  end

  @doc "`profile!/6` of each of `skills`, by skill id, reading what the agent declared at once."
  def profiles!(%Deps{} = d, reader, skills, actor, agent, nil) do
    installs =
      if skills == [],
        do: %{},
        else: d.skills.installs_of(reader, actor.id, agent.id) |> Map.new(&{&1.skill_id, &1})

    Map.new(skills, fn skill ->
      case installs[skill.id] do
        nil -> {skill.id, %AgentProfile{}}
        install -> {skill.id, SkillInstall.profile_of(install)}
      end
    end)
  end

  def profiles!(%Deps{}, _reader, skills, _actor, _agent, declared) do
    Map.new(skills, &{&1.id, Context.ok!(AgentProfile.parse(declared))})
  end

  defp find(d, %{id: id}, reader) when is_binary(id), do: d.skills.get(reader, id)

  defp find(d, %{area: area, name: name}, reader) when is_binary(area) and is_binary(name),
    do: d.skills.find(reader, area, name)

  # a name with no area names the skill of the network
  defp find(d, %{name: name} = cmd, reader) when is_binary(name) and not is_map_key(cmd, :area) do
    case d.skills.system(reader) do
      %Skill{name: ^name} = skill -> skill
      _ -> unnamed!()
    end
  end

  defp find(_d, _cmd, _reader), do: unnamed!()

  defp unnamed!,
    do: Context.fail!(:invalid_input, "Name the skill with id, or with area and name")

  defp label(%{id: id}) when is_binary(id), do: id
  defp label(cmd), do: Enum.map_join(Enum.reject([cmd[:area], cmd[:name]], &is_nil/1), "/", & &1)

  @doc "Whether everybody who sees the area knows of the version: it is or was approved (a retired one too)."
  def public?(%SkillVersion{state: state}), do: state in [:approved, :retired]

  @doc "The versions of a skill the actor may know of: the approved and retired ones, and the others if they review them."
  def readable_versions(%Deps{} = d, actor, skill, reader) do
    for v <- d.skills.versions(reader, skill.id),
        public?(v) or reviewer?(d, actor, v),
        do: v
  end

  @doc """
  The agent that is calling (SK14): the key it acts through, as the edge gives it (`opts.key`, `opts.key_id`).
  A caller with no key (a screen) is `web`.
  """
  def agent(opts) do
    name = Map.get(opts, :key) || "web"
    %{id: Map.get(opts, :key_id) || name, name: name}
  end

  @doc "`stable` or `beta` (default `stable`)."
  def channel!(nil), do: :stable
  def channel!(channel) when channel in [:stable, :beta], do: channel
  def channel!("stable"), do: :stable
  def channel!("beta"), do: :beta
  def channel!(_other), do: Context.fail!(:invalid_input, "channel is stable or beta")

  @doc "What this agent carries of the skill, or a new empty record (it is saved by the caller)."
  def install_of(%Deps{} = d, reader, skill, actor, agent) do
    d.skills.get_install(reader, skill.id, actor.id, agent.id) ||
      SkillInstall.new(%{
        id: Context.next_id(d, "skillinst"),
        skill_id: skill.id,
        area: skill.area,
        actor: actor.id,
        key_id: agent.id,
        key_name: agent.name,
        at: Context.now(d)
      })
  end

  @doc "`level` and `audience` as the owner gave them, checked; the people of the audience must be members."
  def definition!(%Deps{} = d, given) do
    definition = Context.ok!(Skill.definition(Map.take(given, [:level, :audience])))

    for person <- get_in(definition, [:audience, :people]) || [],
        is_nil(Context.resolve(d, person)),
        do: Context.fail!(:unknown_member, "#{person} is not a member of this network")

    definition
  end

  @doc "A version by its number among the given ones, or `not_found`."
  def version!(versions, skill, number) do
    Enum.find(versions, &(&1.version == number)) ||
      Context.fail!(:not_found, "Skill #{skill.name} has no version #{number}")
  end

  @doc "The package of a version as `install` and `get` give it: see `content!/2`."
  def package!(%Deps{} = d, %SkillVersion{package: pkg} = version),
    do: encoded(pkg, content!(d, version))

  @doc """
  The bytes of the package of a version. The system skill keeps its text in the version (SS1); any other is
  read from the vault and checked against the sha256 custody keeps (SK8). The vault
  is never called with locks held: use it before the transaction.
  """
  def content!(%Deps{}, %SkillVersion{package: %{text: text} = pkg}) do
    if TargetKind.fingerprint(text) != pkg.sha256, do: unreadable!()
    text
  end

  def content!(%Deps{} = d, %SkillVersion{package: pkg}) do
    with %Document{} = document <- d.documents.get(d.scope, pkg.document_id),
         %{vault_ref: ref} <- Document.version(document, pkg.document_version),
         %{content: content} <- kept(d, ref),
         true <- TargetKind.fingerprint(content) == pkg.sha256 do
      content
    else
      _ -> unreadable!()
    end
  end

  defp kept(d, ref) do
    with nil <- d.vault.get(d.scope, ref) do
      VaultRead.missing(d.vault, d.scope, ref)
      nil
    end
  rescue
    error in VaultReadError ->
      VaultRead.failed(d.scope, error)
      nil
  end

  defp encoded(pkg, content) do
    %{
      name: pkg.name,
      media_type: pkg.media_type,
      size: byte_size(content),
      sha256: pkg.sha256,
      encoding: "base64",
      content: Base.encode64(content)
    }
  end

  defp unreadable!,
    do: Context.fail!(:content_unavailable, "The package of this version cannot be read")

  @doc """
  Notes in the history of a pending version that the actor got its package (SK7), with its event, and
  returns the version as recorded.
  """
  def record_download!(%Deps{} = d, actor, %Skill{} = skill, %SkillVersion{} = version, opts) do
    key = Map.get(opts, :key, "web")
    ctx = Context.new(d, actor)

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
  end

  @doc "A text of the person: trimmed, at most `max`, nil when empty."
  def notes!(value) do
    text = String.trim(to_string(value || ""))

    cond do
      text == "" ->
        nil

      String.length(text) > @max_notes ->
        Context.fail!(:invalid_input, "notes has at most #{@max_notes} characters")

      true ->
        text
    end
  end

  @doc "Refuses a text that carries what the area does not keep, saying which kind."
  def forbidden!(%Deps{} = d, area, text) do
    case d.forbidden.detect(text || "", area.policy.forbidden_data) do
      [] ->
        :ok

      [f | _] ->
        Context.fail!(
          :forbidden_data,
          ~s|Forbidden data (#{f.rule}): "#{f.match}". Area #{area.id} does not keep it: take it out of the notes|
        )
    end
  end

  # ── how a skill and its versions are shown ───────────────────────────────────────────────────

  @doc "A skill as it is listed or opened: the owner is the area's now, `latest` the greatest approved version."
  def skill_view(%Deps{} = d, %Skill{} = skill, versions, profile \\ nil) do
    area = if not Skill.system?(skill), do: d.areas.get(d.scope, skill.area)

    Context.compact(%{
      id: skill.id,
      name: skill.name,
      area: Skill.public_area(skill),
      kind: if(Skill.system?(skill), do: :system),
      owner: area && area.owner,
      level: skill.level,
      audience: audience(skill),
      archived: if(Skill.archived?(skill), do: true),
      latest: latest(skill, versions, profile),
      beta: beta(skill, versions, profile),
      note: note(versions, profile)
    })
  end

  @doc "How many agents carry each version (SK22): only for who can approve in the area, nothing for anyone else."
  def with_installs(%Deps{} = d, actor, skill, view) do
    if governs?(d, actor, skill),
      do: put_installs(view, d.skills.installs(d.scope, skill.id)),
      else: view
  end

  @doc "The view with how many of `installs` carry each version."
  def put_installs(view, installs) do
    counts = installs |> Enum.filter(& &1.version) |> Enum.frequencies_by(& &1.version)
    Map.put(view, :installs, counts)
  end

  def audience(%Skill{} = skill), do: Map.put(skill.audience, :all, Skill.audience_all?(skill))

  # what a stable agent is offered (the greatest version it can take, SK28)
  defp latest(skill, versions, profile) do
    case SkillVersion.latest_approved(versions, :stable, profile) do
      nil -> nil
      v -> version_view(v, skill)
    end
  end

  # what an agent that asks for beta is offered, when it is not the stable one (SK13)
  defp beta(skill, versions, profile) do
    with %{id: id} = top <- SkillVersion.latest_approved(versions, :beta, profile),
         false <- match?(%{id: ^id}, SkillVersion.latest_approved(versions, :stable, profile)) do
      version_view(top, skill)
    else
      _ -> nil
    end
  end

  # a skill whose approved versions were all retired says so (SK17); one whose versions this agent cannot take, too
  defp note(versions, profile) do
    cond do
      Enum.any?(versions, &(&1.state == :retired)) and
          not Enum.any?(versions, &(&1.state == :approved)) ->
        "No approved version is offered: every approved version was retired"

      profile != nil and Enum.any?(versions, &(&1.state == :approved)) and
          SkillVersion.latest_approved(versions, :beta, profile) == nil ->
        "No approved version suits this agent: see compatibility of each version"

      true ->
        nil
    end
  end

  @doc """
  A version without its package or history. With its `skill`, the deadline is shown only while the skill is
  `required` (SK27): a deadline of a skill that stopped being required says nothing.
  """
  def version_view(%SkillVersion{} = v, skill \\ nil) do
    Context.compact(%{
      id: v.id,
      version: v.version,
      state: v.state,
      notes: v.notes,
      published_by: v.publisher,
      published_at: v.published_at,
      decided_by: v.decided_by,
      decided_at: v.decided_at,
      reason: v.reason,
      channel: if(v.state in [:approved, :retired], do: v.channel),
      retired_by: v.retired_by,
      retired_at: v.retired_at,
      deadline: if(skill == nil or skill.level == :required, do: v.deadline),
      compatibility: if(v.compatibility != %{agents: [], requires: []}, do: v.compatibility),
      sha256: v.package.sha256,
      size: v.package.size,
      package_name: v.package.name
    })
  end

  @doc "The history of the versions, in order; the downloads for review only for who reviews."
  def history(versions, reviewer?) do
    for v <- versions,
        e <- v.history,
        reviewer? or e.kind != :downloaded_for_review,
        do: Map.put(e, :version, v.version)
  end
end
