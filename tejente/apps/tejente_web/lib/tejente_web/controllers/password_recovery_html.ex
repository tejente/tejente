defmodule TejenteWeb.PasswordRecoveryHTML do
  @moduledoc "Pages of the password recovery by e-mail (PWR1..PWR4; mock-up `AccesoRedes`, 'Nueva contraseña')."
  use TejenteWeb, :html

  alias TejenteWeb.Cajetin

  def new(assigns) do
    ~H"""
    <Layouts.access flash={@flash} current_actor={@current_actor} chrome={false}>
      <section class="cj-card">
        <Layouts.brand class="tj-brand-row" />
        <div class="cj-pad cj-stack">
          <h1 class="cj-page-title">{gettext("New password")}</h1>
          <p class="cj-muted">
            {gettext("We send you a link to choose another. It expires in an hour.")}
          </p>
          <form id="recover-form" action={~p"/password/recover"} method="post" class="cj-stack">
            <input type="hidden" name="_csrf_token" value={get_csrf_token()} />
            <Cajetin.field
              id="user_email"
              name="user[email]"
              type="email"
              label={gettext("E-mail")}
              autocomplete="email"
              required
            />
            <Cajetin.button type="submit" class="w-full">{gettext("Send me the link")}</Cajetin.button>
          </form>
          <p class="cj-small"><.link href={~p"/log-in"}>{gettext("← Back to sign in")}</.link></p>
        </div>
      </section>
    </Layouts.access>
    """
  end

  def sent(assigns) do
    ~H"""
    <Layouts.access flash={@flash} current_actor={@current_actor} chrome={false}>
      <section class="cj-card">
        <Layouts.brand class="tj-brand-row" />
        <div class="cj-pad cj-stack">
          <h1 class="cj-page-title">{gettext("New password")}</h1>
          <div id="recover-sent">
            <Cajetin.notice kind={:ok}>
              ✓ {gettext("If the e-mail has an account, the link is on its way.")}
            </Cajetin.notice>
          </div>
          <p class="cj-muted">
            {gettext("It expires in an hour and works once. Check your spam folder too.")}
          </p>
          <p class="cj-muted">
            {gettext("If you do not receive it, ask who administers your network.")}
          </p>
          <p class="cj-small"><.link href={~p"/log-in"}>{gettext("← Back to sign in")}</.link></p>
        </div>
      </section>
    </Layouts.access>
    """
  end

  def edit(assigns) do
    ~H"""
    <Layouts.access flash={@flash} current_actor={@current_actor} chrome={false}>
      <section class="cj-card">
        <Layouts.brand class="tj-brand-row" />
        <div class="cj-pad cj-stack">
          <h1 class="cj-page-title">{gettext("Choose your password")}</h1>
          <p class="cj-muted">
            {gettext("Choose a new one for your account: only you will know it.")}
          </p>
          <div :if={@error} id="reset-error">
            <Cajetin.notice kind={:error}>! {@error}</Cajetin.notice>
          </div>
          <form id="reset-form" action={~p"/password/reset"} method="post" class="cj-stack">
            <input type="hidden" name="_csrf_token" value={get_csrf_token()} />
            <input type="hidden" name="token" value={@token} />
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
      </section>
    </Layouts.access>
    """
  end

  def invalid(assigns) do
    ~H"""
    <Layouts.access flash={@flash} current_actor={@current_actor} chrome={false}>
      <section class="cj-card">
        <Layouts.brand class="tj-brand-row" />
        <div class="cj-pad cj-stack">
          <h1 class="cj-page-title">{gettext("This link no longer works")}</h1>
          <div id="reset-invalid">
            <Cajetin.notice kind={:error}>
              ! {gettext(
                "The link has expired, was already used or does not exist. Ask for a new one."
              )}
            </Cajetin.notice>
          </div>
          <div class="cj-actions">
            <Cajetin.button href={~p"/password/recover"}>{gettext("Ask for another link")}</Cajetin.button>
          </div>
          <p class="cj-small"><.link href={~p"/log-in"}>{gettext("← Back to sign in")}</.link></p>
        </div>
      </section>
    </Layouts.access>
    """
  end
end
