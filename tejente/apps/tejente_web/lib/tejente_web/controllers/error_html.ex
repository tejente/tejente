defmodule TejenteWeb.ErrorHTML do
  @moduledoc """
  This module is invoked by your endpoint in case of errors on HTML requests.

  See config/config.exs.
  """
  use TejenteWeb, :html

  alias TejenteWeb.Cajetin

  def render("404.html", assigns) do
    assigns = Map.merge(%{flash: %{}, current_actor: nil}, Map.new(assigns))

    ~H"""
    <Layouts.access flash={@flash} current_actor={@current_actor} chrome={false}>
      <section class="cj-card cj-pad cj-stack">
        <h1 class="cj-page-title">{gettext("We could not find this page")}</h1>
        <p class="cj-muted">
          {gettext(
            "The link may have changed or you may not have access to what you were looking for."
          )}
        </p>
        <div class="cj-actions">
          <Cajetin.button navigate="/">{gettext("Back to the start")}</Cajetin.button>
        </div>
      </section>
    </Layouts.access>
    """
  end

  def render("500.html", assigns) do
    assigns = Map.merge(%{flash: %{}, current_actor: nil}, Map.new(assigns))

    ~H"""
    <Layouts.access flash={@flash} current_actor={@current_actor} chrome={false}>
      <section class="cj-card cj-pad cj-stack">
        <h1 class="cj-page-title">{gettext("Something went wrong")}</h1>
        <p class="cj-muted">
          {gettext("The operation could not be completed. Try again in a moment.")}
        </p>
        <div class="cj-actions">
          <Cajetin.button navigate="/">{gettext("Back to the start")}</Cajetin.button>
        </div>
      </section>
    </Layouts.access>
    """
  end

  def render(template, _assigns) do
    Phoenix.Controller.status_message_from_template(template)
  end
end
