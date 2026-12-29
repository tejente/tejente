defmodule TejenteWeb.Diagrams.Words do
  @moduledoc """
  What the templates of workflows and cases say alike (ADR-090), in the language of the process. What a
  person wrote (names of phases, what closes them, titles) is never translated.
  """
  use Gettext, backend: TejenteWeb.Gettext

  alias TejenteWeb.Diagrams.Layout
  alias TejenteWeb.Layouts

  def name(names, id), do: Map.get(names, id, id)

  # an external system, by the name the answer gives it (ADR-143)
  def who(%{system: %{name: name}}, _names), do: name
  def who(%{system: id} = system, _names), do: Map.get(system, :name, id)
  def who(%{role: role}, _names), do: Layouts.role_label([role])
  def who(%{agent_of: id}, names), do: gettext("agent of %{name}", name: name(names, id))
  def who(%{person: id}, names), do: name(names, id)
  def who(%{people: []}, _names), do: gettext("nobody yet")
  def who(%{people: people}, names), do: Enum.map_join(people, ", ", &name(names, &1))

  @doc "An owner as the areas name it: a role or a person."
  def owner("role:" <> _ = role, _names), do: Layouts.role_label([role])
  def owner(id, names), do: name(names, id)

  def date(date),
    do: Calendar.strftime(date, pgettext("diagram date format", "%Y-%m-%d"))

  def answer("yes"), do: pgettext("branch answer", "yes")
  def answer("no"), do: pgettext("branch answer", "no")

  def header(area, version, count),
    do:
      Enum.join(
        [
          area,
          gettext("template v%{version}", version: version),
          ngettext("%{count} phase", "%{count} phases", count)
        ],
        " · "
      )

  def generated(date), do: gettext("Generated on %{date}", date: date(date))

  def cut_notice, do: gettext("Long texts are cut to fit the picture")

  @doc "XN3: where case data would go, and stop going, with a waiting version of a workflow."
  def systems(systems) do
    list = Enum.map_join(systems, "; ", &system/1)

    if Enum.all?(systems, &(&1.change == :removed)),
      do: gettext("Case data stops going out: %{systems}", systems: list),
      else: gettext("Case data leaves the network: %{systems}", systems: list)
  end

  defp system(%{change: :removed, name: name}), do: gettext("no longer %{name}", name: name)

  defp system(%{change: change, name: name, events: events}) do
    text = "#{name} (#{Enum.join(events, ", ")})"

    case change do
      :added -> gettext("new: %{system}", system: text)
      :changed -> gettext("other events: %{system}", system: text)
      :told -> text
    end
  end

  @doc "The lines of a picture, with the words they carry."
  def edges(phases),
    do:
      phases
      |> Layout.edges()
      |> Map.put(:labels, %{
        "yes" => answer("yes"),
        "no" => answer("no"),
        blocked: pgettext("diagram line", "blocked")
      })

  @doc "What is said of a phase under its name: who, what closes it, its times and where it leads."
  def phase(phase, index, phases, names) do
    [
      %{
        text: gettext("Responsible: %{who}", who: who(phase.responsible, names)),
        style: :body
      },
      %{text: gettext("To close: %{closes}", closes: phase.closes), style: :sub},
      terms(phase)
    ]
    |> Enum.reject(&is_nil/1)
    |> Kernel.++(routes(phase, index, phases))
    |> Kernel.++(blocked(phase, index, phases, names))
  end

  defp terms(phase) do
    terms =
      [
        phase[:expected_time] &&
          gettext("Expected time: %{time}", time: period(phase.expected_time)),
        phase[:on_overdue] == "reopen" && gettext("If late: back to the role"),
        phase[:requires_approval] && gettext("Needs approval")
      ]
      |> Enum.filter(& &1)

    if terms != [], do: %{text: Enum.join(terms, " · "), style: :sub}
  end

  # an ISO 8601 date duration, such as P2W or P1M3D
  defp period(period) do
    ~r/(\d+)([YMWD])/
    |> Regex.scan(period)
    |> Enum.map_join(" ", fn [_, n, unit] -> amount(unit, String.to_integer(n)) end)
  end

  defp amount("Y", n), do: ngettext("%{count} year", "%{count} years", n)
  defp amount("M", n), do: ngettext("%{count} month", "%{count} months", n)
  defp amount("W", n), do: ngettext("%{count} week", "%{count} weeks", n)
  defp amount("D", n), do: ngettext("%{count} day", "%{count} days", n)

  defp routes(%{branches: branches}, _index, phases) when is_list(branches) do
    branches
    |> Enum.sort_by(& &1.answer, :desc)
    |> Enum.map(fn branch ->
      %{
        text: "#{answer(branch.answer)}: #{go(branch[:to], phases)}",
        style: :sub
      }
    end)
  end

  # the next row needs no words: the thread says it
  defp routes(phase, index, phases) do
    next = phase[:next]
    to = if next, do: position(next, phases), else: length(phases)

    if to == index + 1,
      do: [],
      else: [%{text: gettext("Then: %{route}", route: go(next, phases)), style: :sub}]
  end

  defp go(nil, _phases), do: gettext("the case ends")

  defp go(name, phases),
    do: gettext("go to %{number}. %{phase}", number: position(name, phases) + 1, phase: name)

  defp position(name, phases), do: Enum.find_index(phases, &(&1.name == name))

  defp blocked(%{blocked_exit: exit}, index, phases, _names) when is_binary(exit) do
    to = position(exit, phases)

    text =
      if to < index,
        do: gettext("Blocked: back to %{number}. %{phase}", number: to + 1, phase: exit),
        else: gettext("Blocked: go to %{number}. %{phase}", number: to + 1, phase: exit)

    [%{text: text, style: :state, symbol: :warn}]
  end

  defp blocked(%{blocked_handoff: %{} = to}, _index, _phases, names),
    do: [
      %{
        text: gettext("Blocked: handoff to %{who}", who: who(to, names)),
        style: :state,
        symbol: :warn
      }
    ]

  defp blocked(_phase, _index, _phases, _names), do: []

  @doc "How long something took."
  def duration(seconds) when seconds < 3600, do: gettext("%{n} min", n: div(seconds, 60))
  def duration(seconds) when seconds < 86_400, do: gettext("%{n} h", n: div(seconds, 3600))
  def duration(seconds), do: gettext("%{days} d", days: div(seconds, 86_400))
end
