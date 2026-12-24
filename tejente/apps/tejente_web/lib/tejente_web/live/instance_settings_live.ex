defmodule TejenteWeb.InstanceSettingsLive do
  @moduledoc "The settings of the instance (ML4): a second grid, today with its mail."
  use TejenteWeb, :live_view

  import TejenteWeb.MenuTiles

  @impl true
  def mount(_params, _session, socket),
    do: {:ok, assign(socket, page_title: pgettext("instance menu", "Settings"))}

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.instance flash={@flash} active={:settings} {header_assigns(assigns)}>
      <div class="cj-page-head">
        <h1 class="cj-page-title">{pgettext("instance menu", "Settings")}</h1>
      </div>
      <div class="cj-menu-grid">
        <.tile
          id="email"
          path={~p"/admin/settings/email"}
          label={gettext("E-mail")}
          text={gettext("Mail of the instance: state and test mail")}
        />
      </div>
    </Layouts.instance>
    """
  end
end
