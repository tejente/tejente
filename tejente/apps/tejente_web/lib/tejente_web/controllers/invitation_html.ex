defmodule TejenteWeb.InvitationHTML do
  @moduledoc "The invitation page (mock-up `AdministrarMiembros`, state 7)."
  use TejenteWeb, :html

  alias TejenteWeb.{Cajetin, Format}

  def show(assigns) do
    ~H"""
    <Layouts.access flash={@flash} current_actor={@current_actor} chrome={false}>
      <section class="cj-card" id="invitation">
        <Layouts.brand class="tj-brand-row" />
        <div class="cj-pad cj-stack">
          <h1 class="cj-page-title">
            {gettext("You have been invited to “%{network}”", network: @invitation.network_name)}
          </h1>
          <p>
            {gettext("You will join as %{name}.", name: @invitation.actor_id)}
            <span :if={@invitation.roles != []}>
              {ngettext(
                "Role: %{roles}.",
                "Roles: %{roles}.",
                length(@invitation.roles),
                roles: Enum.map_join(@invitation.roles, ", ", &Layouts.role_label([&1]))
              )}
            </span>
            <span :if={@invitation.admin}>{gettext("You will be able to administer the network.")}</span>
          </p>
          <Cajetin.notice :if={!@logged_in} kind={:warn}>
            ○ {gettext(
              "Sign in or create your account and come back here to join. If the link was already used or expired, ask for another."
            )}
          </Cajetin.notice>
          <Cajetin.notice :if={@error} kind={:error}>! {@error}</Cajetin.notice>
          <.link :if={@error} href={~p"/log-out"} method="delete">{gettext("Sign out")}</.link>
          <div class="cj-actions">
            <.form
              :if={@logged_in && !@error}
              for={%{}}
              action={~p"/invitations/#{@token}/accept"}
              method="post"
              id="accept-form"
              class="contents"
            >
              <Cajetin.button type="submit">{gettext("Join the network")}</Cajetin.button>
            </.form>
            <Cajetin.button :if={!@logged_in} href={~p"/log-in"}>{gettext("Sign in and join")}</Cajetin.button>
            <.link :if={!@logged_in} href={~p"/register"}>{gettext("Create an account")}</.link>
          </div>
        </div>
        <div class="cj-strip">
          <div class="cj-cell cj-label">
            {gettext("Expires on %{date}", date: Format.date(@invitation.expires_at))} · {gettext(
              "single use"
            )}
          </div>
          <div class="cj-cell cj-small">
            {gettext(
              "Not expecting this invitation? Ignore it: nothing is created until you accept it."
            )}
          </div>
        </div>
      </section>
    </Layouts.access>
    """
  end

  def invalid(assigns) do
    ~H"""
    <Layouts.access flash={@flash} current_actor={@current_actor} chrome={false}>
      <section class="cj-card" id="invalid-invitation">
        <div class="cj-pad">
          <h1 class="cj-page-title">{gettext("Invalid invitation")}</h1>
          <p>
            {gettext(
              "The link does not exist, was already used, expired or was revoked. Ask whoever administers the network to send you another."
            )}
          </p>
        </div>
      </section>
    </Layouts.access>
    """
  end
end
