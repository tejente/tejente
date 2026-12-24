defmodule TejenteWeb.LoginCodeHTML do
  @moduledoc "Pages of the sign-in by e-mail code (CL1; mock-up `Acceso`: 'Enviarme un código', 'Código de 6 cifras')."
  use TejenteWeb, :html

  alias TejenteWeb.Cajetin

  def new(assigns) do
    ~H"""
    <Layouts.access flash={@flash} current_actor={@current_actor} chrome={false}>
      <section class="cj-card">
        <Layouts.brand class="tj-brand-row" />
        <div class="cj-pad cj-stack">
          <h1 class="cj-page-title">{gettext("Send me a code")}</h1>
          <p class="cj-muted">
            {gettext(
              "We send you a 6-digit code to sign in without a password. It expires in 10 minutes."
            )}
          </p>
          <form id="code-form" action={~p"/log-in/code"} method="post" class="cj-stack">
            <input type="hidden" name="_csrf_token" value={get_csrf_token()} />
            <Cajetin.field
              id="user_email"
              name="user[email]"
              type="email"
              label={gettext("E-mail")}
              autocomplete="username"
              required
            />
            <Cajetin.button type="submit" class="w-full">{gettext("Send me a code")}</Cajetin.button>
          </form>
          <p class="cj-small">
            <.link href={~p"/log-in"}>{gettext("← Sign in with a password")}</.link>
          </p>
        </div>
      </section>
    </Layouts.access>
    """
  end

  def code(assigns) do
    ~H"""
    <Layouts.access flash={@flash} current_actor={@current_actor} chrome={false}>
      <section class="cj-card">
        <Layouts.brand class="tj-brand-row" />
        <div class="cj-pad cj-stack">
          <h1 class="cj-page-title">{gettext("Sign in with a code")}</h1>
          <div :if={@state == :sent} id="code-sent">
            <Cajetin.notice kind={:ok}>
              ✓ {gettext("We have sent you a code. It expires in 10 minutes.")}
            </Cajetin.notice>
          </div>
          <div :if={@error} id="code-error">
            <Cajetin.notice kind={:error}>! {@error}</Cajetin.notice>
          </div>
          <p class="cj-muted">
            {raw(
              gettext(
                "If the e-mail <strong>%{email}</strong> has an account, the code is on its way. Check your spam folder too.",
                email: @email |> html_escape() |> safe_to_string()
              )
            )}
          </p>
          <p class="cj-muted">
            {gettext("If you do not receive it, ask who administers your network.")}
          </p>
          <form id="code-verify-form" action={~p"/log-in/code/verify"} method="post" class="cj-stack">
            <input type="hidden" name="_csrf_token" value={get_csrf_token()} />
            <input type="hidden" name="request_id" value={@request_id} />
            <input type="hidden" name="user[email]" value={@email} />
            <Cajetin.field
              id="user_code"
              name="user[code]"
              label={gettext("6-digit code")}
              autocomplete="one-time-code"
              inputmode="numeric"
              maxlength="6"
              placeholder="000000"
              required
            />
            <Cajetin.button type="submit" class="w-full">{gettext("Sign in")}</Cajetin.button>
          </form>
          <form id="code-resend-form" action={~p"/log-in/code"} method="post" class="cj-actions">
            <input type="hidden" name="_csrf_token" value={get_csrf_token()} />
            <input type="hidden" name="user[email]" value={@email} />
            <Cajetin.button type="submit" quiet>{gettext("Send another code")}</Cajetin.button>
          </form>
          <p class="cj-small">
            <.link href={~p"/log-in"}>{gettext("← Sign in with a password")}</.link>
          </p>
        </div>
      </section>
    </Layouts.access>
    """
  end
end
