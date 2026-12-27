defmodule TejenteWeb.SignUpHTML do
  @moduledoc """
  Steps 1 and 2 of open registration (OR7, OR17): the e-mail, then its code and the account. With `credit` the
  network includes AI credit, and no OpenRouter key is asked for.
  """
  use TejenteWeb, :html

  alias TejenteWeb.{Cajetin, Onboarding}

  def email(assigns) do
    ~H"""
    <Onboarding.sign_up_shell flash={@flash} step={1} credit={@credit} return_to={~p"/sign-up"}>
      <div>
        <h1 class="cj-page-title">{gettext("Create your network in Tejente")}</h1>
        <p class="cj-page-intro">
          {gettext("You will be its administrator. It takes a few minutes and you install nothing.")}
        </p>
      </div>
      <div>
        <strong>{gettext("Have at hand")}</strong>
        <ul class="cj-legal-list">
          <li>{gettext("An e-mail you can open now.")}</li>
          <li :if={!@credit}>
            {gettext(
              "An OpenRouter key with credit: you pay the AI of your network. The fourth step explains how to create one."
            )}
          </li>
        </ul>
        <p :if={@credit} id="sign-up-credit">
          {gettext(
            "Your network includes a limited AI credit: you need no OpenRouter account or key."
          )}
        </p>
      </div>
      <Cajetin.notice :if={@days > 0} id="sign-up-days" kind={:warn}>
        ! {ngettext(
          "The network lasts %{count} day. Then it is deleted with everything in it, and your account too. We e-mail you before.",
          "The network lasts %{count} days. Then it is deleted with everything in it, and your account too. We e-mail you before.",
          @days
        )}
      </Cajetin.notice>
      <form
        id="sign-up-email"
        class="cj-onboarding-form"
        action={~p"/sign-up/code"}
        method="post"
        data-submit-once
      >
        <input type="hidden" name="_csrf_token" value={get_csrf_token()} />
        <div>
          <Cajetin.field
            id="user_email"
            name="user[email]"
            type="email"
            label={gettext("Your e-mail")}
            value={@email}
            error={@error}
            autocomplete="email"
            describedby="user_email_hint"
            required
          />
          <p id="user_email_hint" class="cj-hint cj-muted">
            {gettext("We send it a code, to check that it is yours.")}
          </p>
        </div>
        <div class="cj-actions">
          <Cajetin.button type="submit">{gettext("Send me a code")}</Cajetin.button>
        </div>
      </form>
    </Onboarding.sign_up_shell>
    """
  end

  def account(assigns) do
    ~H"""
    <Onboarding.sign_up_shell
      flash={@flash}
      step={2}
      credit={@credit}
      return_to={~p"/sign-up/code"}
    >
      <div>
        <h1 class="cj-page-title">{gettext("Confirm your e-mail and create your account")}</h1>
        <p class="cj-page-intro">
          {gettext("We are sending a six-digit code to %{email}. It works once, for 10 minutes.",
            email: @email
          )}
        </p>
      </div>
      <Cajetin.notice :if={@notice} kind={:error}>! {@notice}</Cajetin.notice>
      <form
        id="sign-up-account"
        class="cj-onboarding-form"
        action={~p"/sign-up"}
        method="post"
        data-submit-once
      >
        <input type="hidden" name="_csrf_token" value={get_csrf_token()} />
        <input type="hidden" name="user[email]" value={@email} />
        <input type="hidden" name="user[request_id]" value={@request_id} />
        <Cajetin.field
          id="user_code"
          name="user[code]"
          label={gettext("Code")}
          error={@errors[:code]}
          inputmode="numeric"
          autocomplete="one-time-code"
          maxlength="6"
          required
        />
        <Cajetin.field
          id="user_name"
          name="user[name]"
          label={gettext("Your name")}
          value={@values["name"]}
          error={@errors[:name]}
          autocomplete="name"
          maxlength="60"
          required
        />
        <div>
          <Cajetin.field
            id="user_password"
            name="user[password]"
            type="password"
            label={gettext("Password")}
            placeholder={gettext("Choose a password")}
            error={@errors[:password]}
            autocomplete="new-password"
            describedby="user_password_hint"
            required
          />
          <p id="user_password_hint" class="cj-hint cj-muted">
            {gettext("12 characters or more.")}
          </p>
        </div>
        <Onboarding.terms
          id="user_terms"
          name="user[terms]"
          shown_name="user[legal_shown]"
          error={@errors[:terms]}
        />
        <div class="cj-actions">
          <Cajetin.button type="submit">{gettext("Create the account")}</Cajetin.button>
        </div>
      </form>
      <form
        id="sign-up-another-code"
        action={~p"/sign-up/code"}
        method="post"
        data-submit-once
      >
        <input type="hidden" name="_csrf_token" value={get_csrf_token()} />
        <input type="hidden" name="user[email]" value={@email} />
        <input type="hidden" name="user[request_id]" value={@request_id} />
        <div class="cj-actions">
          <Cajetin.button type="submit" quiet>{gettext("Send another code")}</Cajetin.button>
          <.link id="sign-up-change-email" href={~p"/sign-up"}>{gettext("Change the e-mail")}</.link>
        </div>
      </form>
    </Onboarding.sign_up_shell>
    """
  end
end
