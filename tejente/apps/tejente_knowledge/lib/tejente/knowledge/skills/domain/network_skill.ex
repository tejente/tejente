defmodule Tejente.Knowledge.Skills.Domain.NetworkSkill do
  @moduledoc """
  The text of the skill of a network (SS6–SS11, ADR-084): the core template of the release with its holes
  filled, plus the house rules of the network. Pure; the template is embedded when compiling.

  `core/0` numbers the template: a new template takes a new number, so a release can tell that it changed.
  `important?/1` marks a core an agent that declined the skill should be offered again (SS20).
  """
  alias Tejente.Knowledge.Skills.Domain.SkillVersion

  @template_path Path.expand("../../../../../priv/skills/network_skill_core.md", __DIR__)
  @external_resource @template_path
  @template File.read!(@template_path)

  # one entry per core ever released; the greatest is this release's
  @cores %{
    1 => %{important: false},
    2 => %{important: false},
    3 => %{important: false},
    4 => %{important: false},
    5 => %{important: false},
    6 => %{important: false},
    7 => %{important: true}
  }
  @core @cores |> Map.keys() |> Enum.max()

  @max_name 64
  @max_network_name 100
  @max_topic 300
  @generic_topic "the company's work and criteria"
  @no_rules "None yet."

  @doc "The number of the core of this release."
  @spec core() :: pos_integer()
  def core, do: @core

  @doc "Whether the core `number` is one to offer again to an agent that declined the skill."
  @spec important?(integer()) :: boolean()
  def important?(number), do: match?(%{^number => %{important: true}}, @cores)

  @doc """
  Whether an agent that declined the core `refused` is offered the skill again now that `offered` is (SS20):
  an important core is newer than the refused one and not newer than the offered one.
  """
  @spec reoffer?(integer(), integer(), (integer() -> boolean())) :: boolean()
  def reoffer?(refused, offered, important? \\ &important?/1),
    do: offered > refused and Enum.any?((refused + 1)..offered, important?)

  @doc """
  The name of the skill of network `network_id`: `<id>-net`, or `<id>-net-2` (then 3…) when an area skill
  already holds it (`taken`). The id is cut so the name fits 64 characters.
  """
  @spec name(String.t(), Enumerable.t()) :: String.t()
  def name(network_id, taken) do
    taken = MapSet.new(taken)

    Stream.iterate(1, &(&1 + 1))
    |> Stream.map(&candidate(network_id, &1))
    |> Enum.find(&(not MapSet.member?(taken, &1)))
  end

  defp candidate(network_id, n) do
    suffix = if n == 1, do: "-net", else: "-net-#{n}"

    stem =
      network_id |> String.slice(0, @max_name - byte_size(suffix)) |> String.trim_trailing("-")

    stem <> suffix
  end

  @doc """
  The text of the skill. `name` (of the skill), `network_name`, `network_url`, `description` (may be nil)
  and `house_rules` (inserted byte for byte). The frontmatter takes its values as one line of plain YAML.
  """
  @spec render(map()) :: String.t()
  def render(input) do
    [start, front, body] = String.split(@template, "---\n", parts: 3)
    network_name = one_line(input.network_name, @max_network_name)

    front_values = %{
      "network_name" => yaml(network_name),
      "network_topic" => topic(input[:description])
    }

    body_values = %{
      "network_name" => network_name,
      "network_url" => input.network_url,
      "house_rules" => rules(input[:house_rules])
    }

    # the name of the skill replaces the slug hole and its `-net` suffix: it may be `-net-2`
    front = String.replace(front, "{{network_slug}}-net", input.name)

    Enum.join([start, fill(front, front_values), fill(body, body_values)], "---\n")
  end

  # one pass: a value that looks like a hole stays as it is
  defp fill(text, values),
    do: Regex.replace(~r/\{\{([a-z_]+)\}\}/, text, fn _, key -> Map.fetch!(values, key) end)

  defp one_line(text, max),
    do:
      text
      |> to_string()
      |> String.split()
      |> Enum.join(" ")
      |> String.slice(0, max)
      |> String.trim()

  # a `#` that starts the value or follows a space would open a YAML comment
  defp yaml(text),
    do: text |> String.replace(~r/:(\s|$)/, " -\\1") |> String.replace(~r/(^|\s)#+/, "\\1")

  defp topic(description) do
    case description |> one_line(@max_topic) |> String.trim_trailing(".") do
      "" -> @generic_topic
      topic -> yaml(topic)
    end
  end

  defp rules(rules) when rules in [nil, ""], do: @no_rules
  defp rules(rules), do: rules

  @doc """
  What this release publishes over `versions` of the system skill, given `input` (as `render/1`, without
  `house_rules`): `:keep`, or `{:publish, %{version, text, house_rules}}`.

  The house rules are those of the offered version; with none offered, the newest that are not those of
  a retired rules change (SS16). It keeps when the text is the offered one, when a
  newer core was already published, when this core was taken out of service, and, with every version
  retired, unless this core is new.
  """
  @spec plan([SkillVersion.t()], map()) ::
          :keep | {:publish, %{version: String.t(), text: String.t(), house_rules: String.t()}}
  def plan([], input), do: publish("1.0.0", input, "")

  def plan(versions, input) do
    newest = versions |> Enum.map(&core_of/1) |> Enum.max()
    offered = SkillVersion.latest_approved(versions)
    top = SkillVersion.greatest(versions)
    rules = if offered, do: rules_of(offered), else: rules_left(versions)

    cond do
      newest > @core -> :keep
      withdrawn?(versions, offered) -> :keep
      offered != nil and offered.package.text == text(input, rules) -> :keep
      true -> publish(bump(top.version, newest < @core), input, rules)
    end
  end

  @doc """
  What `setup-update` publishes (SS13): the next patch of `versions` with `rules` and the core of the offered
  version, which must be this release's: no other core can be rendered without bringing one back or
  dropping one. `:keep` when the text would be the offered one.
  """
  @spec amend([SkillVersion.t()], map(), String.t()) ::
          :keep
          | {:publish,
             %{
               version: String.t(),
               text: String.t(),
               house_rules: String.t(),
               rules_change: boolean()
             }}
          | {:error, :no_version | :other_core}
  def amend(versions, input, rules) do
    offered = SkillVersion.latest_approved(versions)

    cond do
      offered == nil -> {:error, :no_version}
      core_of(offered) != @core -> {:error, :other_core}
      offered.package.text == text(input, rules) -> :keep
      true -> amended(versions, input, rules, rules != rules_of(offered))
    end
  end

  # only a version that changes the rules is one whose retirement takes them back
  defp amended(versions, input, rules, changed?) do
    {:publish, next} = publish(bump(SkillVersion.greatest(versions).version, false), input, rules)
    {:publish, Map.put(next, :rules_change, changed?)}
  end

  defp rules_of(version), do: Map.get(version.package, :house_rules, "")

  defp rules_left(versions) do
    withdrawn =
      for %{state: :retired, package: %{rules_change: true}} = v <- versions,
          rules_of(v) != "",
          do: rules_of(v)

    case Enum.reject(versions, &(rules_of(&1) in withdrawn)) do
      [] -> ""
      left -> left |> SkillVersion.greatest() |> rules_of()
    end
  end

  # nothing offered and no new core, or this core retired while an older one is offered
  defp withdrawn?(versions, nil), do: Enum.any?(versions, &(core_of(&1) == @core))

  defp withdrawn?(versions, offered),
    do:
      core_of(offered) < @core and
        Enum.any?(versions, &(&1.state == :retired and core_of(&1) == @core))

  defp publish(version, input, rules),
    do: {:publish, %{version: version, text: text(input, rules), house_rules: rules}}

  defp text(input, rules), do: render(Map.put(input, :house_rules, rules))

  defp core_of(version), do: Map.get(version.package, :core, 0)

  defp bump(number, new_core?) do
    {:ok, %{major: major, minor: minor, patch: patch}} = SkillVersion.parse(number)

    if new_core?,
      do: "#{major}.#{minor + 1}.0",
      else: "#{major}.#{minor}.#{patch + 1}"
  end
end
