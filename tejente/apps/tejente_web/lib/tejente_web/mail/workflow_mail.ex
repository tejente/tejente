defmodule TejenteWeb.Mail.WorkflowMail do
  @moduledoc """
  The e-mail of the workflow subscriptions (WF45, WF49–WF54, ADR-125): what happened, the case, its phase, who
  has it, who did it, the reason and a link, and how to stop it. Names, titles and reasons; never the
  description of a work nor the content of a claim or a document. Written in the language of the person
  (I18N2).

  An item with its own title or body (`:template`) is written with them: fields are replaced once, what has
  braces stays as text, the whole of it is escaped in HTML and only `{{link}}` becomes a link.
  """
  use Gettext, backend: TejenteWeb.Gettext

  alias Tejente.Knowledge.Follows.Domain.Template
  alias TejenteWeb.{Format, Mail, SignedLinks, UnsubscribeToken}

  @system "system:scheduler"

  # what could start a line of its own, reorder what is on screen or reach a header
  @breaks ~r/[\p{Cc}\p{Zl}\p{Zp}\x{202A}-\x{202E}\x{2066}-\x{2069}]+/u

  @doc """
  `input`: `email`, `network`, `network_name`, `names` (actor id to name), `locale`, `items` and
  `over_limit` (the grouped mail above the hourly limit).
  """
  @spec build(map()) :: TejenteWeb.Mail.message()
  def build(%{email: email, items: items} = input) do
    Mail.in_locale(input[:locale], fn ->
      notice = if input[:over_limit], do: [{:plain, over_limit()}], else: []
      stops = items |> Enum.uniq_by(& &1.subscription_id) |> Enum.map(&stop(&1, input.network))
      {subject, content} = content(items, input)
      parts = notice ++ content ++ stops

      %{to: email, subject: subject, text: text(parts), html: html(parts)}
    end)
  end

  # a part is `{:plain, line}`, `{:stop, lines, url}`, `{:own, segments}` or a block of one event
  defp content([%{template: template} = item], input) do
    values = values(item, input)

    subject =
      case template[:title] && filled(template.title, values) do
        nil -> subject([item], input)
        segments -> segments |> Enum.map_join(&elem(&1, 1)) |> one_line()
      end

    subject = if subject == "", do: subject([item], input), else: subject

    case template[:body] do
      nil -> {subject, [block(item, input)]}
      body -> {subject, [{:own, filled(body, values)}]}
    end
  end

  defp content(items, input), do: {subject(items, input), Enum.map(items, &block(&1, input))}

  # in the text of a template the lines stay
  defp filled(text, values), do: text |> Template.clean() |> Template.fill(values)

  # the value of each field; what people wrote stays on one line
  defp values(item, input) do
    %{
      "workflow.name" => item[:workflow],
      "case.name" => item[:case],
      "case.id" => item[:case_id],
      "phase" => item[:phase],
      "phase.previous" => item[:previous_phase],
      "work.title" => item[:title],
      "work.state" => item[:state] && word(item.state),
      "work.outcome" => item[:outcome] && word(item.outcome),
      "assignee" => holders(item, input.names),
      "actor" => name(item[:actor], input.names),
      "reason" => item[:reason],
      "area" => item[:area],
      "date" => at(item)
    }
    |> Map.new(fn {field, value} -> {field, value && clean(value)} end)
    |> Map.merge(%{
      "link" => link(item, input.network),
      "summary" => item[:summary] && Enum.join(summary(item.summary, input.names), "\n")
    })
  end

  defp clean(value), do: String.replace(value, @breaks, " ")

  # one line: a name with a line break stays on it
  defp subject([item], _input),
    do:
      [what(item.name), item[:case], item[:workflow]]
      |> Enum.reject(&is_nil/1)
      |> Enum.join(" · ")
      |> one_line()

  defp subject(items, input),
    do:
      one_line(
        dngettext(
          "mail",
          "%{count} change in the workflows of %{network}",
          "%{count} changes in the workflows of %{network}",
          length(items),
          network: input.network_name
        )
      )

  defp one_line(text),
    do: text |> clean() |> String.split() |> Enum.join(" ") |> String.slice(0, 200)

  # {:block, title, [{label, value}], summary lines, link or nil}
  defp block(item, input) do
    values =
      for {label, value} <- lines(item, input.names), value not in [nil, ""] do
        {label, clean(value)}
      end

    summary = if item[:summary], do: summary(item.summary, input.names), else: []
    {:block, what(item.name), values, summary, link(item, input.network)}
  end

  # WF52: one line by phase reached, and the total
  defp summary(%{steps: steps, total_seconds: total}, names) do
    Enum.map(steps, &step(&1, names)) ++
      [dgettext("mail", "Total: %{duration}", duration: duration(total))]
  end

  defp step(step, names) do
    phase =
      if step.visit > 1,
        do:
          dgettext("mail", "%{phase} (visit %{visit})",
            phase: clean(step.phase),
            visit: step.visit
          ),
        else: clean(step.phase)

    result =
      [step[:outcome] && word(step.outcome), step[:branch] && answer(step.branch)]
      |> Enum.reject(&is_nil/1)
      |> Enum.join(" · ")

    facts =
      [
        result,
        step[:closed_by] &&
          dgettext("mail", "closed by %{name}", name: clean(name(step.closed_by, names))),
        step[:approved_by] &&
          dgettext("mail", "approved by %{name}", name: clean(name(step.approved_by, names))),
        duration(step.duration_seconds)
      ]
      |> Enum.reject(&(&1 in [nil, ""]))

    "#{phase}: #{Enum.join(facts, ", ")}"
  end

  defp answer(branch) do
    case to_string(branch) do
      "yes" -> dgettext("mail", "yes")
      "no" -> dgettext("mail", "no")
      other -> other
    end
  end

  defp duration(seconds) when seconds < 60, do: "#{seconds} s"
  defp duration(seconds) when seconds < 3600, do: "#{div(seconds, 60)} min"

  defp duration(seconds) when seconds < 86_400,
    do: two(div(seconds, 3600), "h", div(rem(seconds, 3600), 60), "min")

  defp duration(seconds),
    do: two(div(seconds, 86_400), "d", div(rem(seconds, 86_400), 3600), "h")

  defp two(big, unit, 0, _), do: "#{big} #{unit}"
  defp two(big, unit, small, small_unit), do: "#{big} #{unit} #{small} #{small_unit}"

  defp lines(item, names) do
    [
      {dgettext("mail", "Workflow"), item[:workflow]},
      {dgettext("mail", "Case"), item[:case]},
      {dgettext("mail", "Phase"), item[:phase]},
      {dgettext("mail", "Previous phase"), item[:previous_phase]},
      {dgettext("mail", "Goes to"), item[:to]},
      {dgettext("mail", "Work"), item[:title]},
      {dgettext("mail", "State"), item[:state] && word(item.state)},
      {dgettext("mail", "Outcome"), item[:outcome] && word(item.outcome)},
      {dgettext("mail", "Who has it"), holders(item, names)},
      {dgettext("mail", "By"), name(item[:actor], names)},
      {dgettext("mail", "Reason"), item[:reason]},
      {dgettext("mail", "Date"), at(item)}
    ]
  end

  defp holders(%{assignees: [_ | _] = ids}, names),
    do: Enum.map_join(ids, ", ", &name(&1, names))

  defp holders(%{system: name}, _names), do: name
  defp holders(%{role: role}, _names), do: role
  defp holders(_item, _names), do: nil

  defp name(nil, _names), do: nil
  defp name(@system, _names), do: dgettext("mail", "Tejente")
  defp name(id, names), do: Map.get(names, id, id)

  # a workflow has no page of its own: only what is of a case links
  defp link(%{case_id: id}, network), do: SignedLinks.base() <> "/n/#{network}/cases/#{id}"
  defp link(_item, _network), do: nil

  # WF53: the link of this subscription, and the way an agent has
  defp stop(item, network) do
    workflow = clean(item[:workflow] || item.subscription_id)

    {:stop,
     [
       dgettext("mail", "To stop the messages of %{workflow}, open this link and confirm:",
         workflow: workflow
       )
     ], UnsubscribeToken.url(network, item.subscription_id),
     dgettext("mail", "You can also ask your agent: workflow unsubscribe, id %{id}.",
       id: item.subscription_id
     )}
  end

  # dates are kept and shown in UTC
  defp at(item), do: Format.datetime(item[:at]) <> " UTC"

  defp over_limit,
    do:
      dgettext(
        "mail",
        "You reached the limit of messages in the last hour, so this one brings together as much of what was " <>
          "waiting as fits. The rest is sent once the hour has passed, and what has not been sent 48 hours " <>
          "after it happened is dropped."
      )

  defp what("case.started"), do: dgettext("mail", "Case started")
  defp what("case.advanced"), do: dgettext("mail", "Case advanced")
  defp what("case.finished"), do: dgettext("mail", "Case finished")
  defp what("case.stalled"), do: dgettext("mail", "Case stalled: nobody can do its next phase")
  defp what("case.blocked"), do: dgettext("mail", "Case blocked")
  defp what("case.resumed"), do: dgettext("mail", "Case resumed")
  defp what("case.cancelled"), do: dgettext("mail", "Case cancelled")
  defp what("work.created"), do: dgettext("mail", "Work created")
  defp what("work.assigned"), do: dgettext("mail", "Work assigned")
  defp what("work.state_changed"), do: dgettext("mail", "Work changed state")
  defp what("work.closed"), do: dgettext("mail", "Work closed")
  defp what("work.overdue"), do: dgettext("mail", "Work overdue")
  defp what("workflow.proposed"), do: dgettext("mail", "Workflow version proposed")
  defp what("workflow.approved"), do: dgettext("mail", "Workflow version approved")
  defp what("workflow.rejected"), do: dgettext("mail", "Workflow version rejected")
  defp what("workflow.archived"), do: dgettext("mail", "Workflow archived")

  defp word(:open), do: dgettext("mail", "open")
  defp word(:in_progress), do: dgettext("mail", "in progress")
  defp word(:blocked), do: dgettext("mail", "blocked")
  defp word(:done), do: dgettext("mail", "done")
  defp word(:rejected), do: dgettext("mail", "rejected")
  defp word(:obsolete), do: dgettext("mail", "obsolete")

  defp text(parts), do: Enum.map_join(parts, "\n", &plain/1)

  defp plain({:plain, line}), do: line <> "\n"
  defp plain({:own, segments}), do: Enum.map_join(segments, &elem(&1, 1)) <> "\n"

  defp plain({:stop, lines, url, agent}),
    do: Enum.map_join(lines ++ [url, agent], &(&1 <> "\n"))

  defp plain({:block, title, values, summary, link}) do
    [title | Enum.map(values, fn {label, value} -> "#{label}: #{value}" end)]
    |> Kernel.++(if summary == [], do: [], else: [dgettext("mail", "Summary") <> ":" | summary])
    |> Kernel.++(List.wrap(link))
    |> Enum.map_join(&(&1 <> "\n"))
  end

  # everything is escaped; only our own links become links
  defp html(parts), do: Enum.map_join(parts, &rich/1)

  defp rich({:plain, line}), do: "<p>#{escape(line)}</p>\n"

  defp rich({:own, segments}) do
    body =
      Enum.map_join(segments, fn
        {:link, url} -> anchor(url)
        {:text, text} -> text |> escape() |> String.replace("\n", "<br>\n")
      end)

    "<p>#{body}</p>\n"
  end

  # words for the link: the address, with its token, is in the plain text
  defp rich({:stop, lines, url, agent}) do
    link = anchor(url, dgettext("mail", "Stop these mails"))
    "<p>#{Enum.map_join(lines, &escape/1)}<br>#{link}<br>#{escape(agent)}</p>\n"
  end

  defp rich({:block, title, values, summary, link}) do
    rows =
      Enum.map_join(values, fn {label, value} -> "<br>#{escape(label)}: #{escape(value)}" end)

    story =
      if summary == [],
        do: "",
        else:
          "<br>#{escape(dgettext("mail", "Summary"))}:" <>
            Enum.map_join(summary, &"<br>#{escape(&1)}")

    case_link = if link, do: "<br>" <> anchor(link), else: ""
    "<p><strong>#{escape(title)}</strong>#{rows}#{story}#{case_link}</p>\n"
  end

  defp anchor(url), do: anchor(url, url)
  defp anchor(url, words), do: ~s(<a href="#{escape(url)}">#{escape(words)}</a>)

  defp escape(text), do: text |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()
end
