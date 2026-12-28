defmodule Tejente.Knowledge.Skills.Application.Diff do
  @moduledoc """
  skill diff (SK33, SK38–SK41, ADR-136): what changes between two versions of a skill, to tell the person
  before updating or approving. `cmd`: `id`, or `area` and `name` (the network skill by name alone); `from`,
  `to`, `path` (one file), `channel` and `agent`, all optional. `opts`: `key`, `key_id` of the calling agent.

  `from` is by default the version this agent reported and `to` the one it is offered. An approved version
  is compared by whoever sees the skill. A retired one shows lines, sizes and sha256 only to who received it
  through `install` or `setup` with any of their agents, who published it and who governs the skill. A
  pending one is for its reviewers, as the download of `get`, which each call records; a rejected one is
  not compared. Both packages are read from the vault before the transaction that records (rule 8) and are
  not kept. Nothing is judged and nothing is installed.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Skills.Application.{PackageReader, Support}
  alias Tejente.Knowledge.Skills.Domain.{PackageDiff, Skill, SkillInstall, SkillVersion}

  # code points of the notes and of the reason of a version in the answer
  @max_text 2000
  @max_number 256
  @max_path 2048

  @why "Lines, sizes and sha256 of a retired version are shown only to who received it with install " <>
         "or setup, who published it and who governs the skill: names and kinds of change only"

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, opts \\ %{}),
    do: Context.run(fn -> diff(d, actor_id, cmd, opts) end)

  defp diff(d, actor_id, cmd, opts) do
    actor = Context.resolve!(d, actor_id)
    skill = Support.visible_skill!(d, actor, cmd, d.scope)

    if Skill.archived?(skill) and not Support.governs?(d, actor, skill),
      do: Support.archived!(skill)

    versions = d.skills.versions(d.scope, skill.id)
    readable = Enum.filter(versions, &(Support.public?(&1) or Support.reviewer?(d, actor, &1)))

    # as get: nothing approved and nothing of theirs to review, the skill is not there for them
    if readable == [], do: Context.fail!(:not_found, "Skill #{skill.name} not found")

    agent = Support.agent(opts)
    install = d.skills.get_install(d.scope, skill.id, actor.id, agent.id)
    profile = Support.profile!(d, d.scope, skill, actor, agent, cmd[:agent])
    channel = channel!(cmd[:channel], install)
    path = text!(cmd[:path], "path", @max_path)

    from = from!(skill, readable, text!(cmd[:from], "from", @max_number), install)
    to = to!(skill, readable, text!(cmd[:to], "to", @max_number), versions, channel, profile)

    answer = answer(skill, from, to)

    cond do
      from.id == to.id ->
        unchanged(answer, "from and to are the same version: nothing changes")

      from.package.sha256 == to.package.sha256 ->
        unchanged(answer, "The two versions carry the same package: nothing changes")

      true ->
        compare(d, actor, skill, from, to, answer, path, opts)
    end
  end

  defp text!(nil, _field, _max), do: nil
  defp text!(value, _field, max) when is_binary(value) and byte_size(value) <= max, do: value

  defp text!(_value, field, max),
    do: Context.fail!(:invalid_input, "#{field} is a text of at most #{max} bytes")

  defp channel!(nil, %SkillInstall{channel: channel}), do: channel
  defp channel!(given, _install), do: Support.channel!(given)

  defp from!(skill, readable, nil, %SkillInstall{version: number}) when is_binary(number),
    do: version!(skill, readable, number)

  defp from!(_skill, _readable, nil, _install),
    do:
      Context.fail!(
        :invalid_input,
        "This agent has reported no version of the skill: send from, the version you have"
      )

  defp from!(skill, readable, number, _install), do: version!(skill, readable, number)

  defp to!(skill, readable, nil, versions, channel, profile) do
    case SkillVersion.latest_approved(versions, channel, profile) do
      nil ->
        Context.fail!(
          :no_version_available,
          "Skill #{skill.name} has no approved version offered to this agent: send to"
        )

      offered ->
        version!(skill, readable, offered.version)
    end
  end

  defp to!(skill, readable, number, _versions, _channel, _profile),
    do: version!(skill, readable, number)

  # a version the actor may not know of answers as one that does not exist
  defp version!(skill, readable, number) do
    version = Support.version!(readable, skill, number)

    if version.state == :rejected,
      do:
        Context.fail!(
          :version_rejected,
          "Version #{number} of #{skill.name} was rejected: it is not compared"
        )

    version
  end

  defp answer(skill, from, to) do
    older? = SkillVersion.greatest([from, to]).id == from.id and from.id != to.id

    Context.compact(%{
      skill_id: skill.id,
      name: skill.name,
      area: Skill.public_area(skill),
      from: shown(from),
      to: shown(to),
      older: if(older?, do: true),
      note:
        if(older?, do: "to is older than from: going to it is going back to an earlier version")
    })
  end

  # what everybody who sees the skill is told of a version
  defp shown(version),
    do:
      version
      |> Support.version_view()
      |> Map.take([:version, :state, :notes, :channel, :reason, :sha256])
      |> Map.new(fn
        {key, text} when key in [:notes, :reason] -> {key, bounded(text)}
        other -> other
      end)

  # stored texts are bounded in graphemes, which have no bound themselves
  defp bounded(text) do
    case text |> String.codepoints() |> Enum.split(@max_text) do
      {_all, []} -> text
      {head, _rest} -> Enum.join(head) <> "…"
    end
  end

  defp unchanged(answer, note),
    do: Map.merge(answer, %{changed: false, files: [], note: note})

  defp compare(d, actor, skill, from, to, answer, path, opts) do
    restricted? = not (entitled?(d, actor, skill, from) and entitled?(d, actor, skill, to))
    old = Support.content!(d, from)
    new = Support.content!(d, to)

    answer = Map.put(answer, :changed, true)

    result =
      case {read!(skill, from, old), read!(skill, to, new)} do
        {{:ok, a}, {:ok, b}} ->
          marks = if entitled?(d, actor, skill, to), do: :content, else: :names
          files(answer, a, b, restricted: restricted?, marks: marks, path: path)

        {a, b} ->
          why =
            for {{:unreadable, why}, v} <- [{a, from}, {b, to}],
                do: "version #{v.version}: #{why}"

          Map.merge(answer, %{
            files: [],
            not_listed:
              "The package changed (its sha256 differs) but its files are not listed. " <>
                Enum.join(why, ". ")
          })
      end

    # as get: the download of a pending version is recorded when it is given, not when refused
    for v <- [from, to], SkillVersion.reviewable?(v) do
      Support.record_download!(d, actor, skill, v, opts)
    end

    result
  end

  defp files(answer, a, b, opts) do
    case PackageDiff.compare(a, b, opts) do
      {:ok, result} ->
        answer
        |> Map.merge(result)
        |> then(&if(opts[:restricted], do: Map.put(&1, :restricted, @why), else: &1))
        |> then(
          &if(result.files == [],
            do: Map.put(&1, :note, "No file changes between them"),
            else: &1
          )
        )

      {:error, :unknown_path} ->
        Context.fail!(:not_found, "No file at that path changes between these versions")
    end
  end

  # SK39: a retired version is what somebody once had; its content is for who had it or answers for it
  defp entitled?(d, actor, skill, %SkillVersion{state: :retired} = version) do
    version.publisher == actor.id or Support.governs?(d, actor, skill) or
      Enum.any?(d.skills.installs(d.scope, skill.id), &received?(&1, actor.id, version.version))
  end

  defp entitled?(_d, _actor, _skill, _version), do: true

  # any agent of the person, any time: `delivered` is what install and setup note
  defp received?(%SkillInstall{actor: actor} = install, actor, number) do
    install.delivered_version == number or
      Enum.any?(
        List.wrap(install.history),
        &match?(%{kind: :delivered, detail: %{version: ^number}}, &1)
      )
  end

  defp received?(_install, _actor, _number), do: false

  defp read!(skill, version, content) do
    case PackageReader.read(content) do
      {:error, refusal} -> refused!(skill, version, refusal)
      read -> read
    end
  end

  defp refused!(skill, version, refusal) do
    what = "Version #{version.version} of #{skill.name}"

    {code, why} =
      case refusal do
        {:too_large, _} ->
          {:package_too_large,
           "expands to more than #{div(PackageReader.max_bytes(), 1024 * 1024)} MB"}

        :too_many_files ->
          {:package_too_large, "has more than #{PackageReader.max_files()} files"}

        {:repeated_path, path} ->
          {:package_repeated_path, "has two entries with the same path, #{inspect(path)}"}
      end

    Context.fail!(code, "#{what} #{why}: it cannot be compared")
  end
end
