defmodule TejenteWeb.UserSessionHTML do
  @moduledoc "Sign-in (states 1 and 2 of the mock-up `AccesoRedes`)."
  use TejenteWeb, :html

  import TejenteWeb.Cajetin, only: [field: 1, notice: 1]
  import TejenteWeb.Onboarding, only: [language_picker: 1]
  alias TejenteWeb.{Cajetin, OpenRegistration}
  alias TejenteWeb.Mail.AccountMail

  def new(assigns) do
    assigns =
      Map.merge(assigns, %{
        recovery?: AccountMail.available?(),
        sign_up?: OpenRegistration.state() == :open
      })

    ~H"""
    <Layouts.access flash={@flash} current_actor={@current_actor} chrome={false}>
      <section class="cj-card">
        <Layouts.brand class="tj-brand-row" />
        <div class="cj-pad cj-stack">
          <div class="cj-lang-row">
            <.language_picker return_to={~p"/log-in"} />
          </div>
          <h1 class="cj-page-title">{gettext("Sign in")}</h1>
          <p class="cj-muted">
            {gettext(
              "Sign in with your e-mail and your password. Then you will choose the Tejente network."
            )}
          </p>
          <div :if={@error} id="login-error">
            <.notice kind={:error}>! {@error}</.notice>
          </div>
          <form id="login-form" action={~p"/log-in"} method="post" class="cj-stack">
            <input type="hidden" name="_csrf_token" value={get_csrf_token()} />
            <.field
              id="user_email"
              name="user[email]"
              type="email"
              label={gettext("E-mail")}
              value={@form[:email].value}
              autocomplete="username"
              required
            />
            <.field
              id="user_password"
              name="user[password]"
              type="password"
              label={gettext("Password")}
              placeholder={gettext("Your password")}
              autocomplete="current-password"
              required
            />
            <p :if={@recovery?} id="forgot-link" class="cj-small">
              <.link href={~p"/password/recover"}>{gettext("Forgot it?")}</.link>
            </p>
            <p :if={!@recovery?} id="pw-help" class="cj-small">
              {gettext("Forgot it? Ask whoever administers the network to reset it.")}
            </p>
            <Cajetin.button type="submit" class="w-full">{gettext("Sign in")}</Cajetin.button>
          </form>
          <p :if={@recovery?} id="code-link" class="cj-small">
            {gettext("Prefer not to type the password?")}
            <.link href={~p"/log-in/code"}>{gettext("Send me a code")}</.link>
          </p>
          <p :if={!@sign_up?} class="cj-small">
            {gettext("No account? It is created when you accept the invitation of your organization.")}
          </p>
        </div>
        <div :if={@sign_up?} id="sign-up" class="cj-pad cj-stack cj-try">
          <h2 class="font-bold">{gettext("Do you want to try Tejente?")}</h2>
          <p class="cj-muted">
            {gettext("Create your account and a network of your own, installing nothing.")}
          </p>
          <Cajetin.button quiet href={~p"/sign-up"} class="w-full">
            {gettext("Create account and network")}
          </Cajetin.button>
        </div>
        <div class="cj-strip">
          <div class="cj-cell cj-label">
            {gettext("The networks you belong to will appear after you sign in.")}
          </div>
        </div>
        <div class="cj-strip" id="legal-links">
          <div class="cj-cell cj-small">
            <.link href={~p"/legal/terms"}>{gettext("Terms of use")}</.link>
          </div>
          <div class="cj-cell cj-small">
            <.link href={~p"/legal/privacy"}>{gettext("Privacy policy")}</.link>
          </div>
        </div>
      </section>
    </Layouts.access>
    """
  end
end

defmodule TejenteWeb.UserRegistrationHTML do
  @moduledoc "Registration from an invitation (AUTH11; design: cajetín split card)."
  use TejenteWeb, :html

  alias TejenteWeb.Cajetin

  def new(assigns) do
    ~H"""
    <Layouts.access flash={@flash} current_actor={@current_actor} width={:wide} chrome={false}>
      <Cajetin.split>
        <:aside>
          <Layouts.brand class="cj-split-brand" />
          <h1 class="cj-split-title">{gettext("Your account.")}<br />{gettext("Your networks.")}</h1>
          <p class="cj-split-copy">
            {gettext(
              "One account per person. Then you choose which network you work in and in what role."
            )}
          </p>
          <div class="cj-split-invite">
            <span>{gettext("Invitation")}</span>
            <strong>{@invitation.network_name}</strong>
            <span>{@invitation.actor_id} · {roles(@invitation.roles)}</span>
          </div>
          <div class="cj-split-rows">
            <div><span>{gettext("Account")}</span><strong>{gettext("One per person")}</strong></div>
            <div>
              <span>{gettext("Networks")}</span><strong>{gettext("You choose them later")}</strong>
            </div>
            <div>
              <span>{gettext("Session")}</span><strong>{gettext("Only this browser")}</strong>
            </div>
          </div>
        </:aside>

        <div class="cj-top">
          <span class="cj-label">{gettext("Sign up")}</span>
          <h2>{gettext("Create an account")}</h2>
        </div>
        <p class="cj-muted">
          {gettext("The account is created with the e-mail of the invitation. Choose your password.")}
        </p>
        <.form for={@form} id="registration-form" action={~p"/register"} class="cj-stack">
          <div class="cj-field">
            <label for="user_email">{gettext("E-mail")}</label>
            <input
              id="user_email"
              type="email"
              value={@invitation.email}
              autocomplete="username"
              readonly
            />
          </div>
          <Cajetin.field
            id="user_password"
            name="user[password]"
            type="password"
            label={gettext("Password")}
            error={error(@form, :password)}
            autocomplete="new-password"
            minlength="12"
            required
          />
          <p class="cj-hint">{gettext("At least 12 characters.")}</p>
          <Cajetin.field
            id="user_password_confirmation"
            name="user[password_confirmation]"
            type="password"
            label={gettext("Repeat the password")}
            error={error(@form, :password_confirmation)}
            autocomplete="new-password"
            minlength="12"
            required
          />
          <TejenteWeb.Onboarding.legal_shown id="user_terms-shown" name="user[legal_shown]" />
          <label class="cj-choice">
            <input type="checkbox" name="user[terms]" value="true" required />
            <span>
              {gettext("I accept the")}
              <.link href={~p"/legal/terms"} target="_blank">{gettext("terms of use")}</.link>
              {gettext("and the")}
              <.link href={~p"/legal/privacy"} target="_blank">{gettext("privacy policy")}</.link>.
            </span>
          </label>
          <div
            :if={error(@form, :terms)}
            id="user_terms-error"
            class="cj-notice cj-error"
            role="alert"
          >
            ! {error(@form, :terms)}
          </div>
          <Cajetin.button type="submit" class="w-full">{gettext("Create account")}</Cajetin.button>
        </.form>
        <p class="cj-small">
          {gettext("Already have an account?")} <.link href={~p"/log-in"}>{gettext("Sign in")}</.link>
        </p>
        <div class="cj-register-note">
          ○ {gettext(
            "When the account is created you will go back to the invitation to join %{network}.",
            network: @invitation.network_name
          )}
        </div>
      </Cajetin.split>
    </Layouts.access>
    """
  end

  defp error(form, field) do
    case form[field].errors do
      [{message, _opts} | _] -> message
      _ -> nil
    end
  end

  defp roles([]), do: gettext("No role")

  defp roles(roles),
    do: Enum.map_join(roles, ", ", &Layouts.role_label([&1]))
end
