defmodule TejenteWeb.LegalHTML do
  @moduledoc "The terms of use and the privacy policy (AUTH17), with the text of the instance or saying that it is pending."
  use TejenteWeb, :html

  alias TejenteWeb.Cajetin

  def page(assigns) do
    ~H"""
    <Layouts.access flash={@flash} current_actor={@current_actor} chrome={false}>
      <section class="cj-card" id="legal">
        <Layouts.brand class="tj-brand-row" />
        <div class="cj-pad cj-stack">
          <h1 class="cj-page-title">{@title}</h1>
          <Cajetin.notice :if={!@blocks} kind={:warn}>
            ○ {gettext("The text is pending publication.")}
          </Cajetin.notice>
          <.block :for={block <- @blocks || []} block={block} />
        </div>
        <div class="cj-strip">
          <div class="cj-cell"><.link href={~p"/"}>{gettext("← Back")}</.link></div>
        </div>
      </section>
    </Layouts.access>
    """
  end

  attr :block, :any, required: true

  defp block(%{block: {:ul, items}} = assigns) do
    assigns = assign(assigns, :items, items)

    ~H"""
    <ul class="cj-legal-list">
      <li :for={item <- @items}><.inline parts={item} /></li>
    </ul>
    """
  end

  defp block(%{block: {kind, parts}} = assigns) do
    assigns = assign(assigns, tag: to_string(kind), parts: parts)

    ~H"""
    <.dynamic_tag tag_name={@tag} class={@tag != "p" && "font-bold"}>
      <.inline parts={@parts} />
    </.dynamic_tag>
    """
  end

  attr :parts, :list, required: true

  # one line per part, and `phx-no-format`: a space added around a link would be shown before the full stop
  defp inline(assigns) do
    ~H"""
    <%= for part <- @parts do %><.part part={part} /><% end %>
    """noformat
  end

  attr :part, :any, required: true

  defp part(%{part: {:link, label, href}} = assigns) do
    assigns = assign(assigns, label: label, href: href)
    ~H|<a href={@href} rel="noopener noreferrer">{@label}</a>|
  end

  defp part(%{part: {:bold, text}} = assigns) do
    assigns = assign(assigns, :text, text)
    ~H|<strong>{@text}</strong>|
  end

  defp part(%{part: {:text, text}} = assigns) do
    assigns = assign(assigns, :text, text)
    ~H|{@text}|
  end
end
