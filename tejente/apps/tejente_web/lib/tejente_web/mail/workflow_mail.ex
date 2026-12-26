defmodule TejenteWeb.Mail.WorkflowMail do
  @moduledoc """
  The e-mail of the workflow subscriptions (WF45, ADR-125): what happened, the case, its phase, who has it,
  who did it, the reason and a link, and how to stop it. Names, titles and reasons; never the description of a
  work nor the content of a claim or a document. Written in the language of the person (I18N2).
  """
  use Gettext, backend: TejenteWeb.Gettext

  alias TejenteWeb.{Format, Mail}

  @system "system:scheduler"

  # what could start a line of its own in the plain text, or reorder it on screen
  @breaks ~r/[\p{Cc}\p{Zl}\p{Zp}\x{202A}-\x{202E}\x{2066}-\x{2069}]+/u

  @doc "`input`: `email`, `network`, `network_name`, `names` (actor id to name), `locale` and `items`."
  @spec build(map()) :: TejenteWeb.Mail.message()
  def build(%{email: email, items: items} = input) do
    Mail.in_locale(input[:locale], fn ->
      blocks = Enum.map(items, &block(&1, input))
      stops = items |> Enum.map(& &1.subscription_id) |> Enum.uniq() |> Enum.map(&stop/1)

      %{
        to: email,
        subject: subject(items, input),
        text: text(blocks, stops),
        html: html(blocks, stops)
      }
    end)
  end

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

  defp one_line(text), do: text |> String.split() |> Enum.join(" ") |> String.slice(0, 200)

  # {title, [{label, value}], link or nil}
  defp block(item, input) do
    values =
      for {label, value} <- lines(item, input.names), value not in [nil, ""] do
        {label, String.replace(value, @breaks, " ")}
      end

    {what(item.name), values, link(item, input.network)}
  end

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
      {dgettext("mail", "Date"), Format.datetime(item[:at])}
    ]
  end

  defp holders(%{assignees: [_ | _] = ids}, names),
    do: Enum.map_join(ids, ", ", &name(&1, names))

  defp holders(%{role: role}, _names), do: role
  defp holders(_item, _names), do: nil

  defp name(nil, _names), do: nil
  defp name(@system, _names), do: dgettext("mail", "Tejente")
  defp name(id, names), do: Map.get(names, id, id)

  # a workflow has no page of its own: only what is of a case links
  defp link(%{case_id: id}, network) do
    base =
      if Mail.public_url() == "", do: TejenteWeb.Endpoint.url(), else: Mail.public_url()

    base <> "/n/#{network}/cases/#{id}"
  end

  defp link(_item, _network), do: nil

  defp stop(id),
    do:
      dgettext(
        "mail",
        "To stop these messages, ask your agent to end the subscription: workflow unsubscribe, id %{id}.",
        id: id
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

  defp text(blocks, stops) do
    body =
      Enum.map_join(blocks, "\n", fn {title, lines, link} ->
        [title | Enum.map(lines, fn {label, value} -> "#{label}: #{value}" end)]
        |> Kernel.++(List.wrap(link))
        |> Enum.map_join(&(&1 <> "\n"))
      end)

    body <> "\n" <> Enum.map_join(stops, &(&1 <> "\n"))
  end

  # everything is escaped; only the link becomes a link
  defp html(blocks, stops) do
    body =
      Enum.map_join(blocks, fn {title, lines, link} ->
        rows =
          Enum.map_join(lines, fn {label, value} ->
            "<br>#{escape(label)}: #{escape(value)}"
          end)

        anchor = if link, do: ~s(<br><a href="#{escape(link)}">#{escape(link)}</a>), else: ""
        "<p><strong>#{escape(title)}</strong>#{rows}#{anchor}</p>\n"
      end)

    body <> Enum.map_join(stops, &"<p>#{escape(&1)}</p>\n")
  end

  defp escape(text), do: text |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()
end
