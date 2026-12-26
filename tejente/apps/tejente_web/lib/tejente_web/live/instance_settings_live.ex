defmodule TejenteWeb.InstanceSettingsLive do
  @moduledoc "The settings of the instance (ML4): a second grid, with its mail, its registration (OR1) and its legal texts (LT9)."
  use TejenteWeb, :live_view

  import TejenteWeb.MenuTiles

  alias Tejente.Shared.Authorization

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
        <.tile
          :if={Authorization.allowed?(@current_actor, "networks.registration.manage")}
          id="registration"
          path={~p"/admin/settings/registration"}
          label={gettext("Registration")}
          text={gettext("Whether anybody can create an account and a network")}
        />
        <.tile
          :if={Authorization.allowed?(@current_actor, "accounts.legal_texts.manage")}
          id="legal"
          path={~p"/admin/settings/legal"}
          label={gettext("Legal texts")}
          text={gettext("Terms of use and privacy policy")}
        />
      </div>
    </Layouts.instance>
    """
  end
end
