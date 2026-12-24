defmodule TejenteWeb.NetworkConfigLive do
  @moduledoc "The settings of a network for its administrators (ML6): a second grid, General and E-mail."
  use TejenteWeb, :live_view

  import TejenteWeb.MenuTiles

  @impl true
  def mount(_params, _session, socket),
    do: {:ok, assign(socket, page_title: pgettext("network menu", "Settings"))}

  @impl true
  def handle_info(_message, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.net flash={@flash} active={:admin} {net_assigns(assigns)}>
      <div class="cj-page-head">
        <h1 class="cj-page-title">{pgettext("network menu", "Settings")}</h1>
      </div>
      <div class="cj-menu-grid">
        <.tile
          id="general"
          path={~p"/n/#{@network}/settings/network"}
          label={gettext("General")}
          text={gettext("Name, language and limits")}
        />
        <.tile
          id="email"
          path={~p"/n/#{@network}/settings/email"}
          label={gettext("E-mail")}
          text={gettext("The mail the network sends with")}
        />
      </div>
    </Layouts.net>
    """
  end
end
