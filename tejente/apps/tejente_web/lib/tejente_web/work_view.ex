defmodule TejenteWeb.WorkView do
  @moduledoc """
  How a work is shown (request 17, WK13): the marks of its state, priority and due date, always a
  symbol and a word, and the dates in the language of the person (words through Gettext, dates by `Format`). Pure functions and two small components; no use case here.
  """
  use Phoenix.Component
  use Gettext, backend: TejenteWeb.Gettext

  alias TejenteWeb.Format

  @standing [:open, :in_progress, :blocked]
  @closed [:done, :rejected, :obsolete]

  def standing, do: @standing
  def closed, do: @closed
  def states, do: @standing ++ @closed

  attr :state, :atom, required: true

  def state_mark(assigns) do
    {symbol, word, kind} = state_data(assigns.state)
    assigns = assign(assigns, symbol: symbol, word: word, kind: kind)

    ~H"""
    <span class={["cj-mark", @kind]} data-work-state={@state}>{@symbol} {@word}</span>
    """
  end

  @doc "The mark of a work that cannot start yet (WK40)."
  def waiting_mark(assigns) do
    ~H"""
    <span class="cj-mark cj-warn" data-work-waiting>◷ {gettext("Waiting")}</span>
    """
  end

  attr :priority, :atom, required: true

  def priority_mark(assigns) do
    {symbol, word, kind} = priority_data(assigns.priority)
    assigns = assign(assigns, symbol: symbol, word: word, kind: kind)

    ~H"""
    <span class={["cj-mark", @kind]} data-work-priority={@priority}>{@symbol} {@word}</span>
    """
  end

  attr :work, :map, required: true
  attr :now, :any, required: true

  def due_mark(assigns) do
    ~H"""
    <span :if={is_nil(@work.due_at)}>—</span>
    <span :if={@work.due_at && overdue?(@work, @now)} class="cj-mark cj-warn" data-work-overdue>
      ! {gettext("overdue for %{ago}", ago: days_ago(@work.due_at, @now))}
    </span>
    <span :if={@work.due_at && !overdue?(@work, @now)}>{date(@work.due_at)}</span>
    """
  end

  def state_label(state), do: elem(state_data(state), 1)
  def priority_label(priority), do: elem(priority_data(priority), 1)

  defp state_data(:open), do: {"○", pgettext("work state", "open"), "cj-todo"}
  defp state_data(:in_progress), do: {"▶", pgettext("work state", "in progress"), "cj-todo"}
  defp state_data(:blocked), do: {"!", pgettext("work state", "blocked"), "cj-warn"}
  defp state_data(:done), do: {"✓", pgettext("work state", "done"), "cj-active"}
  defp state_data(:rejected), do: {"–", pgettext("work state", "rejected"), "cj-expired"}
  defp state_data(:obsolete), do: {"–", pgettext("work state", "obsolete"), "cj-expired"}

  defp priority_data(:urgent), do: {"↑↑", pgettext("work priority", "urgent"), "cj-error"}
  defp priority_data(:high), do: {"↑", pgettext("work priority", "high"), "cj-warn"}
  defp priority_data(:normal), do: {"–", pgettext("work priority", "normal"), "cj-expired"}
  defp priority_data(:low), do: {"↓", pgettext("work priority", "low"), "cj-expired"}

  def overdue?(%{state: state, due_at: %DateTime{} = due}, now),
    do: state in @standing and DateTime.compare(due, now) == :lt

  def overdue?(_work, _now), do: false

  defp days_ago(due, now) do
    case div(DateTime.diff(now, due), 86_400) do
      0 -> gettext("today")
      n -> gettext("%{days} d", days: n)
    end
  end

  @doc "`Dec 15, 2026` (`15 dic 2026`), with the time when asked: `Dec 15, 2026, 12:47 PM`."
  def date(at, with_time \\ false)
  def date(nil, _), do: "—"

  def date(%DateTime{} = at, with_time) do
    if with_time, do: Format.datetime(at), else: Format.date(at)
  end

  @doc "The value of a `datetime-local`/`date` input as a UTC date time, or `nil` when empty."
  def parse_due(value) when value in [nil, ""], do: nil

  def parse_due(value) do
    iso = if String.length(value) == 10, do: value <> "T12:00:00Z", else: value <> ":00Z"

    case DateTime.from_iso8601(iso) do
      {:ok, at, _} -> at
      _ -> :error
    end
  end

  def due_input(nil), do: nil
  def due_input(%DateTime{} = at), do: Calendar.strftime(at, "%Y-%m-%d")

  @doc """
  One history entry in words. `titles` names the works of the dependencies by id; one it does not have is
  said by its short id.
  """
  def entry_text(%{kind: :dependency_added, detail: %{id: id}}, titles),
    do: gettext("Now waits for %{work}", work: named(id, titles))

  def entry_text(%{kind: :dependency_removed, detail: %{id: id}}, titles),
    do: gettext("No longer waits for %{work}", work: named(id, titles))

  def entry_text(%{kind: :state, detail: %{anyway: true, from: from, to: to}}, _titles),
    do:
      gettext("From “%{from}” to “%{to}”, though it still waited",
        from: state_label(from),
        to: state_label(to)
      )

  def entry_text(entry, _titles), do: entry_text(entry)

  defp named(id, titles) do
    case titles do
      %{^id => title} -> gettext("“%{text}”", text: title)
      _ -> short_id(id)
    end
  end

  @doc "The first characters of the id of a work, as the screens show it."
  def short_id(id), do: id |> String.replace_prefix("work_", "") |> String.slice(0, 8)

  defp entry_text(%{kind: :created}), do: gettext("Created")

  defp entry_text(%{kind: :assigned, detail: %{to: to}}),
    do: gettext("Assigned to %{names}", names: Enum.join(to, ", "))

  defp entry_text(%{kind: :unassigned, detail: %{from: from}}),
    do: gettext("Removed from %{names}", names: Enum.join(from, ", "))

  defp entry_text(%{kind: :state, detail: %{from: from, to: to}}),
    do: gettext("From “%{from}” to “%{to}”", from: state_label(from), to: state_label(to))

  defp entry_text(%{kind: :edited, detail: %{fields: fields}}),
    do: gettext("Changed: %{fields}", fields: Enum.map_join(fields, ", ", &field_name/1))

  defp entry_text(%{kind: :linked}), do: gettext("Links changed")

  defp entry_text(%{kind: :claimed, detail: %{key: key}}),
    do: gettext("Claimed by agent %{agent}", agent: key)

  defp entry_text(%{kind: :agent_assigned, detail: %{to: to, agent: agent}}),
    do: gettext("Agent %{agent} assigned to %{name}", agent: agent, name: to)

  defp entry_text(%{kind: :handed_over, detail: %{from: from, to: to}}),
    do:
      gettext("Handed from %{from} to %{to} by a new version of the workflow",
        from: Enum.join(from, ", "),
        to: Enum.join(to, ", ")
      )

  defp entry_text(_other), do: gettext("Change")

  defp field_name(field) do
    case to_string(field) do
      "title" -> gettext("title")
      "description" -> gettext("description")
      "acceptance" -> gettext("acceptance criterion")
      "priority" -> gettext("priority")
      "due_at" -> gettext("due date")
      "lease_minutes" -> gettext("lease")
      other -> other
    end
  end

  @doc "The page a link of a work opens, if it has one."
  def link_path(network, %{type: :claim, id: id}), do: "/n/#{network}/claims/#{id}"
  def link_path(network, %{type: :document, id: id}), do: "/n/#{network}/documents/#{id}"
  def link_path(network, %{type: :work, id: id}), do: "/n/#{network}/work/#{id}"
  def link_path(_network, _gap), do: nil

  def link_word(%{type: :claim}), do: gettext("claim")
  def link_word(%{type: :document}), do: gettext("document")
  def link_word(%{type: :gap}), do: gettext("gap")
  def link_word(%{type: :work}), do: gettext("work")
end
