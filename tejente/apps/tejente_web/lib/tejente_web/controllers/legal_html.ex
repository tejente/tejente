defmodule TejenteWeb.LegalHTML do
  @moduledoc "The terms of use and the privacy policy (AUTH17). Blank until their text is given."
  use TejenteWeb, :html

  alias TejenteWeb.Cajetin

  def terms(assigns) do
    ~H"""
    <.page title={gettext("Terms of use")} flash={@flash} current_actor={@current_actor} />
    """
  end

  def privacy(assigns) do
    ~H"""
    <.page title={gettext("Privacy policy")} flash={@flash} current_actor={@current_actor} />
    """
  end

  attr :title, :string, required: true
  attr :flash, :map, required: true
  attr :current_actor, :any, default: nil

  defp page(assigns) do
    ~H"""
    <Layouts.access flash={@flash} current_actor={@current_actor} chrome={false}>
      <section class="cj-card" id="legal">
        <Layouts.brand class="tj-brand-row" />
        <div class="cj-pad cj-stack">
          <h1 class="cj-page-title">{@title}</h1>
          <Cajetin.notice kind={:warn}>
            ○ {gettext("The text is pending publication.")}
          </Cajetin.notice>
        </div>
        <div class="cj-strip">
          <div class="cj-cell"><.link href={~p"/"}>{gettext("← Back")}</.link></div>
        </div>
      </section>
    </Layouts.access>
    """
  end
end
