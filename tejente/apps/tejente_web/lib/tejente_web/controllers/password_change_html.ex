defmodule TejenteWeb.PasswordChangeHTML do
  @moduledoc "The page of the forced change of a temporary password (AUTH12; mock-up `CambioClave`)."
  use TejenteWeb, :html

  alias TejenteWeb.Cajetin

  def new(assigns) do
    ~H"""
    <Layouts.access flash={@flash} current_actor={@current_actor} chrome={false}>
      <section class="cj-card">
        <Layouts.brand class="tj-brand-row" />
        <Cajetin.notice kind={:warn}>
          ! {gettext("You signed in with a temporary password.")}
        </Cajetin.notice>
        <div class="cj-pad cj-stack">
          <h1 class="cj-page-title">{gettext("Choose your password")}</h1>
          <p class="cj-muted">
            {gettext(
              "Whoever administers the network gave you a temporary password. Choose one of your own to continue: only you will know it."
            )}
          </p>
          <div :if={@error} id="change-error">
            <Cajetin.notice kind={:error}>! {@error}</Cajetin.notice>
          </div>
          <form id="change-form" action={~p"/change-password"} method="post" class="cj-stack">
            <input type="hidden" name="_csrf_token" value={get_csrf_token()} />
            <Cajetin.field
              id="user_email"
              name="user[email]"
              type="email"
              label={gettext("E-mail")}
              value={@email}
              autocomplete="username"
              readonly
            />
            <Cajetin.field
              id="user_password"
              name="user[password]"
              type="password"
              label={gettext("New password")}
              autocomplete="new-password"
              minlength="12"
              maxlength="72"
              required
            />
            <p class="cj-small">
              {gettext("Between 12 and 72 characters. A phrase is better than a word.")}
            </p>
            <Cajetin.field
              id="user_password_confirmation"
              name="user[password_confirmation]"
              type="password"
              label={gettext("Repeat it")}
              autocomplete="new-password"
              minlength="12"
              maxlength="72"
              required
            />
            <Cajetin.button type="submit" class="w-full">{gettext("Save and sign in")}</Cajetin.button>
          </form>
          <p class="cj-small">
            {gettext(
              "When you save it your other sessions are closed. Your connected agents keep working."
            )}
          </p>
        </div>
        <div class="cj-strip">
          <div class="cj-cell cj-label">
            {gettext("Until you change it you cannot enter your networks.")}
          </div>
          <div class="cj-cell">
            <.link href={~p"/log-out"} method="delete" class="font-bold">{gettext("Sign out")}</.link>
          </div>
        </div>
      </section>
    </Layouts.access>
    """
  end
end
