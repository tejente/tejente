defmodule TejenteWeb.Onboarding do
  @moduledoc """
  The shell of the onboarding of the instance (ON9): the side panel with its three steps and the instance
  account, the step number and the language selector. Each step puts its own content in it. Also the language
  selector itself, which the sign-in page uses too (ON1).
  """
  use TejenteWeb, :html

  alias TejenteWeb.{Cajetin, Locale}

  @steps 3

  @doc "A button per supported language; the one in use is pressed. `return_to` is the page it is on."
  attr :return_to, :string, required: true

  def language_picker(assigns) do
    assigns = assign(assigns, :current, Gettext.get_locale(TejenteWeb.Gettext))

    ~H"""
    <form id="language-picker" action={~p"/language"} method="post">
      <input type="hidden" name="_csrf_token" value={get_csrf_token()} />
      <input type="hidden" name="return_to" value={@return_to} />
      <div class="cj-lang" role="group" aria-label={gettext("Language")}>
        <button
          :for={{code, name} <- Locale.options()}
          type="submit"
          name="locale"
          value={code}
          lang={code}
          aria-pressed={to_string(code == @current)}
        >
          {name}
        </button>
      </div>
    </form>
    """
  end

  @doc "The page of one step (1 to 3), or the page once it is over (4), which has no language selector."
  attr :flash, :map, required: true
  attr :step, :integer, required: true
  attr :email, :string, default: nil
  attr :return_to, :string, default: nil
  slot :inner_block, required: true

  def shell(assigns) do
    assigns = assign(assigns, total: @steps, steps: steps())

    ~H"""
    <div class="cj cj-access-page">
      <Layouts.flash_group flash={@flash} />
      <main class="cj-main cj-onboarding-main">
        <div class="cj-onboarding">
          <aside class="cj-split-aside">
            <Layouts.brand class="cj-onboarding-brand" />
            <.step_list steps={@steps} step={@step} />
            <div id="onboarding-account" class="cj-split-invite cj-onboarding-account">
              <span>{gettext("Instance account")}</span>
              <strong>{@email}</strong>
              <p>{gettext("Creates and manages networks. It does not enter them.")}</p>
              <.link id="setup-sign-out" href={~p"/log-out"} method="delete">
                {gettext("Sign out")}
              </.link>
            </div>
          </aside>
          <div class="cj-split-main">
            <div class="cj-onboarding-top">
              <span class="cj-label">{position(@step, @total)}</span>
              <.language_picker :if={@return_to} return_to={@return_to} />
            </div>
            {render_slot(@inner_block)}
          </div>
        </div>
      </main>
    </div>
    """
  end

  attr :steps, :list, required: true
  attr :step, :integer, required: true

  defp step_list(assigns) do
    ~H"""
    <ol id="onboarding-steps" class="cj-onboarding-steps">
      <li
        :for={{title, number} <- Enum.with_index(@steps, 1)}
        data-state={state(number, @step)}
        aria-current={number == @step && "step"}
      >
        <span class="cj-step-number" aria-hidden="true">
          {if number < @step, do: "✓", else: number}
        </span>
        <span>
          <span class="cj-step-state">{state_word(state(number, @step))}</span>
          <strong>{title}</strong>
        </span>
      </li>
    </ol>
    """
  end

  @doc """
  The page of one step of open registration (OR7, OR8): the frame of `shell/1` with its five steps, four with
  `credit` (OR17: there is no key step). On a narrow screen the list gives way to its number. `email` is the
  account, once there is one; `network` is its network, once it is created.
  """
  attr :flash, :map, required: true
  attr :step, :integer, required: true
  attr :email, :string, default: nil
  attr :network, :string, default: nil
  attr :credit, :boolean, default: false
  attr :return_to, :string, required: true
  slot :inner_block, required: true

  def sign_up_shell(assigns) do
    assigns = assign(assigns, :steps, sign_up_steps(assigns.credit))

    ~H"""
    <div class="cj cj-access-page">
      <Layouts.flash_group flash={@flash} />
      <main class="cj-main cj-onboarding-main">
        <div class="cj-onboarding cj-sign-up">
          <aside class="cj-split-aside">
            <Layouts.brand class="cj-onboarding-brand" />
            <.step_list steps={@steps} step={@step} />
            <div id="sign-up-side" class="cj-split-invite cj-onboarding-account">
              <%= if @email do %>
                <span>{gettext("Your account")}</span>
                <strong>{@email}</strong>
                <p :if={!@network}>
                  {gettext("If you leave now, signing in brings you back to this step.")}
                </p>
                <p :if={@network}>{gettext("Administers %{network}.", network: @network)}</p>
                <.link id="sign-up-sign-out" href={~p"/log-out"} method="delete">
                  {gettext("Sign out")}
                </.link>
              <% else %>
                <span>{gettext("Do you have an account?")}</span>
                <p>{gettext("Sign in with your e-mail and your password.")}</p>
                <.link id="sign-up-sign-in" href={~p"/log-in"}>{gettext("Sign in")}</.link>
              <% end %>
            </div>
          </aside>
          <div class="cj-split-main">
            <div class="cj-onboarding-top">
              <span class="cj-label">{position(@step, length(@steps))}</span>
              <.language_picker return_to={@return_to} />
            </div>
            {render_slot(@inner_block)}
          </div>
        </div>
      </main>
    </div>
    """
  end

  @doc """
  The page of the onboarding of a network (ON22): the network and who administers it on top, and its two
  steps. `step` is 1 (connect the agent) or 2 (invite). Without `agent?` the first one is never shown as done: the
  invitation can be opened by its address.
  """
  attr :flash, :map, required: true
  attr :network_name, :string, required: true
  attr :member_name, :string, required: true
  attr :step, :integer, required: true
  attr :agent?, :boolean, default: true
  attr :return_to, :string, default: nil
  slot :inner_block, required: true

  def network_shell(assigns) do
    steps =
      for {title, number} <- Enum.with_index(network_steps(), 1),
          do: {title, number, network_state(number, assigns.step, assigns.agent?)}

    assigns = assign(assigns, :steps, steps)

    ~H"""
    <div class="cj">
      <header class="cj-header">
        <Layouts.brand class="cj-brand" />
        <div id="welcome-network" class="cj-netname cj-welcome-netname">
          <span class="cj-net-label">{gettext("Network")}</span>
          <span class="cj-net-name">{@network_name}</span>
        </div>
        <div id="welcome-account" class="cj-account">
          <span class="cj-avatar" aria-hidden="true">{Layouts.initials(@member_name)}</span>
          <span>
            <span class="cj-label cj-welcome-role">{gettext("Administers the network")}</span>
            <span class="cj-welcome-name">{@member_name}</span>
          </span>
        </div>
      </header>
      <Layouts.flash_group flash={@flash} />
      <main class="cj-main cj-welcome-main">
        <div class="cj-welcome">
          <ol id="welcome-steps" class="cj-stepbar">
            <li
              :for={{title, number, state} <- @steps}
              data-state={state}
              aria-current={number == @step && "step"}
            >
              <span class="cj-step-number" aria-hidden="true">
                {if state == "done", do: "✓", else: number}
              </span>
              <span>
                <span class="cj-label">{state_word(state)}</span>
                <strong>{title}</strong>
              </span>
            </li>
          </ol>
          <div class="cj-welcome-body">
            <div class="cj-onboarding-top">
              <span class="cj-label">{gettext("First steps in the network")}</span>
              <.language_picker :if={@return_to} return_to={@return_to} />
            </div>
            {render_slot(@inner_block)}
          </div>
        </div>
      </main>
    </div>
    """
  end

  @doc """
  Step 3 (ON14): who will administer the network, with the form of each way. The choice only shows its form
  (CSS), so it works on the page of the LiveView and on the one of a refused request alike. With
  `confirm_email` (mail configured, ON37) "Me" asks for the e-mail alone, to send it a code.
  """
  attr :network, :map, required: true
  attr :who, :string, default: "me", values: ["me", "other"]
  attr :values, :map, default: %{}
  attr :errors, :map, default: %{}
  attr :notice, :string, default: nil
  attr :confirm_email, :boolean, required: true

  def administrator(assigns) do
    ~H"""
    <div>
      <h1 class="cj-page-title">
        {gettext("Who will administer %{network}?", network: @network.name)}
      </h1>
      <p class="cj-page-intro">
        {gettext(
          "The network needs its own account, with an e-mail other than the instance one. So whoever manages the server does not see what is inside."
        )}
      </p>
    </div>
    <Cajetin.notice :if={@notice} kind={:error}>! {@notice}</Cajetin.notice>
    <div class="cj-who">
      <fieldset class="cj-who-options">
        <legend class="cj-sr-only">{gettext("Who administers the network")}</legend>
        <label class="cj-choice">
          <input type="radio" id="who-me" name="who-choice" checked={@who == "me"} />
          <span>
            <strong>{gettext("Me, with another account")}</strong>
            <small>{gettext("You create it now and enter the network.")}</small>
          </span>
        </label>
        <label class="cj-choice">
          <input type="radio" id="who-other" name="who-choice" checked={@who == "other"} />
          <span>
            <strong>{gettext("Someone else")}</strong>
            <small>{gettext("They receive an invitation and create their account.")}</small>
          </span>
        </label>
      </fieldset>

      <.who_form
        id="setup-own"
        who="me"
        action={if @confirm_email, do: ~p"/setup/administrator/code", else: ~p"/setup/administrator"}
      >
        <% mine = if @who == "me", do: {@values, @errors}, else: {%{}, %{}} %>
        <% {values, errors} = mine %>
        <.own_name :if={!@confirm_email} values={values} errors={errors} />
        <div>
          <Cajetin.field
            id="own-email"
            name="admin[email]"
            type="email"
            label={gettext("Your work e-mail")}
            value={values["email"]}
            error={errors[:email]}
            autocomplete="off"
            describedby={if @confirm_email, do: "own-email-hint", else: "email-not-confirmed"}
            required
          />
          <p :if={@confirm_email} id="own-email-hint" class="cj-hint cj-muted">
            {gettext(
              "We send it a code, to check that you read it: it is what recovers the password."
            )}
          </p>
          <p :if={!@confirm_email} id="email-not-confirmed" class="cj-hint cj-muted">
            {gettext(
              "Without mail the e-mail is not confirmed, and it is what recovers the password: check it."
            )}
          </p>
        </div>
        <%= if @confirm_email do %>
          <div class="cj-actions">
            <Cajetin.button type="submit">{gettext("Send me a code")}</Cajetin.button>
          </div>
        <% else %>
          <.own_account errors={errors} />
        <% end %>
      </.who_form>

      <.who_form id="setup-other" who="other" action={~p"/setup/administrator"}>
        <% theirs = if @who == "other", do: {@values, @errors}, else: {%{}, %{}} %>
        <% {values, errors} = theirs %>
        <Cajetin.field
          id="other-name"
          name="admin[name]"
          label={gettext("Their name")}
          value={values["name"]}
          error={errors[:name]}
          autocomplete="off"
          maxlength="60"
          required
        />
        <Cajetin.field
          id="other-email"
          name="admin[email]"
          type="email"
          label={gettext("Their e-mail")}
          value={values["email"]}
          error={errors[:email]}
          autocomplete="off"
          required
        />
        <div class="cj-actions">
          <Cajetin.button type="submit">{gettext("Create invitation")}</Cajetin.button>
        </div>
      </.who_form>
    </div>
    """
  end

  @doc """
  ON37: the page of the code. The e-mail is fixed; the code, the name, the password and the terms are sent
  together, so no password is kept between two requests. `sent` is false when the mail could not be sent.
  """
  attr :address, :string, required: true
  attr :request_id, :string, required: true
  attr :sent, :boolean, default: true
  attr :values, :map, default: %{}
  attr :errors, :map, default: %{}
  attr :notice, :string, default: nil

  def confirm_email(assigns) do
    ~H"""
    <div>
      <h1 class="cj-page-title">{gettext("Confirm your e-mail")}</h1>
      <p :if={@sent} class="cj-page-intro">
        {gettext("We have sent a six-digit code to %{email}. It works once, for 10 minutes.",
          email: @address
        )}
      </p>
    </div>
    <Cajetin.notice :if={!@sent} kind={:error}>
      ! {gettext("The code could not be sent to %{email}.", email: @address)}
    </Cajetin.notice>
    <Cajetin.notice :if={@notice} kind={:error}>! {@notice}</Cajetin.notice>
    <form
      id="setup-confirm"
      class="cj-onboarding-form"
      action={~p"/setup/administrator"}
      method="post"
      data-submit-once
    >
      <input type="hidden" name="_csrf_token" value={get_csrf_token()} />
      <input type="hidden" name="who" value="me" />
      <input type="hidden" name="admin[email]" value={@address} />
      <input type="hidden" name="admin[request_id]" value={@request_id} />
      <input type="hidden" name="admin[sent]" value={to_string(@sent)} />
      <Cajetin.field
        id="own-code"
        name="admin[code]"
        label={gettext("Code")}
        error={@errors[:code]}
        inputmode="numeric"
        autocomplete="one-time-code"
        maxlength="6"
        required
      />
      <.own_name values={@values} errors={@errors} />
      <.own_account errors={@errors} />
    </form>
    <form
      id="setup-another-code"
      action={~p"/setup/administrator/code"}
      method="post"
      data-submit-once
    >
      <input type="hidden" name="_csrf_token" value={get_csrf_token()} />
      <input type="hidden" name="who" value="me" />
      <input type="hidden" name="admin[email]" value={@address} />
      <input type="hidden" name="admin[request_id]" value={@request_id} />
      <input type="hidden" name="admin[sent]" value={to_string(@sent)} />
      <div class="cj-actions">
        <Cajetin.button type="submit" quiet>{gettext("Send another code")}</Cajetin.button>
        <.link id="setup-change-email" href={~p"/setup"}>{gettext("Change the e-mail")}</.link>
      </div>
    </form>
    <div class="cj-small">
      <p>
        {gettext(
          "If no code arrives, correct the mail on the server, or remove its configuration and restart Tejente; nothing is lost:"
        )}
      </p>
      <p>{one_at_a_time()}</p>
      <code :for={command <- mail_off_commands()} class="cj-check-command">{command}</code>
      <.other_ways />
    </div>
    """
  end

  @doc "What goes with several commands of the server: they are not to be pasted as one block."
  @spec one_at_a_time() :: String.t()
  def one_at_a_time,
    do:
      gettext(
        "Run them one at a time: config set asks for the value, and a command pasted meanwhile would be stored as that value."
      )

  @guide "https://github.com/tejente/tejente/blob/dev/docs/ENVIRONMENT.md#how-to-set-and-change-one"

  @doc "What to do where there is no `tejente` command: it only comes with the install script (ON40)."
  def other_ways(assigns) do
    assigns = assign(assigns, :guide, @guide)

    ~H"""
    <p id="other-ways" class="cj-small">
      {gettext(
        "The sudo tejente commands only exist with the install script. If you installed Tejente another way, change the variable in your .env file or in your panel and deploy again."
      )}
      <a href={@guide} target="_blank" rel="noopener noreferrer">{gettext("How to do it")}</a>
    </p>
    """
  end

  defp mail_off_commands do
    Enum.map(TejenteWeb.Mail.variables(), &"sudo tejente config set #{&1} --clear") ++
      ["sudo tejente restart"]
  end

  attr :values, :map, required: true
  attr :errors, :map, required: true

  defp own_name(assigns) do
    ~H"""
    <Cajetin.field
      id="own-name"
      name="admin[name]"
      label={gettext("Your name")}
      value={@values["name"]}
      error={@errors[:name]}
      autocomplete="name"
      maxlength="60"
      required
    />
    """
  end

  # what creates the account, on the page that is sent last
  attr :errors, :map, required: true

  defp own_account(assigns) do
    ~H"""
    <div>
      <Cajetin.field
        id="own-password"
        name="admin[password]"
        type="password"
        label={gettext("Password")}
        placeholder={gettext("Choose a password")}
        error={@errors[:password]}
        autocomplete="new-password"
        describedby="own-password-hint"
        required
      />
      <p id="own-password-hint" class="cj-hint cj-muted">{gettext("12 characters or more.")}</p>
    </div>
    <.terms
      id="own-terms"
      name="admin[terms]"
      shown_name="admin[legal_shown]"
      error={@errors[:terms]}
    />
    <div class="cj-actions">
      <Cajetin.button type="submit">
        {gettext("Create the account and enter the network")}
      </Cajetin.button>
    </div>
    <p class="cj-small">
      {gettext("The instance session will be closed and you will enter with the new account.")}
    </p>
    """
  end

  @doc "The name and the address of a network that is about to be created (ON12, OR8)."
  attr :form, :map, required: true
  attr :errors, :map, required: true
  attr :address_prefix, :string, required: true

  def network_fields(assigns) do
    ~H"""
    <Cajetin.field
      id="network-name"
      name="network[name]"
      label={gettext("Network name")}
      value={@form["name"]}
      error={@errors[:name]}
      autocomplete="off"
      maxlength="100"
      required
    />
    <div class="cj-field">
      <label for="network-address">{gettext("Address")}</label>
      <div class="cj-address">
        <span class="cj-address-prefix" id="network-address-prefix">{@address_prefix}</span>
        <input
          id="network-address"
          name="network[address]"
          type="text"
          value={@form["address"]}
          maxlength="63"
          autocomplete="off"
          autocapitalize="off"
          spellcheck="false"
          aria-invalid={@errors[:address] && "true"}
          aria-describedby={
            if @errors[:address],
              do: "network-address-error network-address-hint",
              else: "network-address-hint"
          }
        />
      </div>
      <div
        :if={@errors[:address]}
        id="network-address-error"
        class="cj-notice cj-error"
        role="alert"
      >
        ! {@errors[:address]}
      </div>
      <p id="network-address-hint" class="cj-small">
        {gettext("It comes from the name. The name can be changed later; the address cannot.")}
      </p>
    </div>
    """
  end

  @doc "LT13: the mark of the texts that a form which creates an account shows."
  attr :id, :string, required: true
  attr :name, :string, required: true

  # ignored on a patch: the box stays ticked, so what it accepts must not change under it
  def legal_shown(assigns) do
    ~H"""
    <div id={@id} phx-update="ignore">
      <input
        type="hidden"
        name={@name}
        value={TejenteWeb.LegalAcceptance.mark(Gettext.get_locale(TejenteWeb.Gettext))}
      />
    </div>
    """
  end

  @doc "The terms and the privacy policy, to accept."
  attr :id, :string, required: true
  attr :name, :string, required: true
  attr :shown_name, :string, required: true
  attr :error, :string, default: nil

  def terms(assigns) do
    ~H"""
    <div>
      <.legal_shown id={"#{@id}-shown"} name={@shown_name} />
      <label class="cj-terms">
        <input
          id={@id}
          type="checkbox"
          name={@name}
          value="true"
          aria-invalid={@error && "true"}
          aria-describedby={@error && "#{@id}-error"}
          required
        />
        <.terms_sentence />
      </label>
      <div :if={@error} id={"#{@id}-error"} class="cj-notice cj-error" role="alert">
        ! {@error}
      </div>
    </div>
    """
  end

  # one line per part, and `phx-no-format`: a space added around a link would be shown before the full stop
  defp terms_sentence(assigns) do
    ~H"""
    <Cajetin.sentence
      text={
        gettext("I accept the %{terms} and the %{privacy}.", terms: "%{terms}", privacy: "%{privacy}")
      }
      phx-no-format
    >
      <:part name="terms"><.link href={~p"/legal/terms"} target="_blank">{gettext("terms of use")}</.link></:part>
      <:part name="privacy"><.link href={~p"/legal/privacy"} target="_blank">{gettext("privacy policy")}</.link></:part>
    </Cajetin.sentence>
    """
  end

  attr :id, :string, required: true
  attr :who, :string, required: true
  attr :action, :string, required: true
  slot :inner_block, required: true

  defp who_form(assigns) do
    ~H"""
    <form
      id={@id}
      class="cj-who-form"
      action={@action}
      method="post"
      data-submit-once
    >
      <input type="hidden" name="_csrf_token" value={get_csrf_token()} />
      <input type="hidden" name="who" value={@who} />
      {render_slot(@inner_block)}
    </form>
    """
  end

  @doc """
  One row of a list of checks: what is checked, a sentence, what to type when something is wrong, and its
  state with symbol and word.
  """
  attr :id, :string, required: true
  attr :name, :string, required: true
  attr :status, :atom, required: true, values: [:ok, :warning, :blocked, :checking]
  attr :commands, :list, default: []
  attr :ways, :list, default: [], doc: "alternative ways, each `%{id:, title:, commands:}`"
  slot :inner_block, required: true

  def check_row(assigns) do
    {symbol, word, kind} = mark(assigns.status)
    assigns = assign(assigns, symbol: symbol, word: word, kind: kind)

    ~H"""
    <li id={@id} data-status={@status}>
      <div class="cj-check-body">
        <strong>{@name}</strong>
        <span class="cj-muted">{render_slot(@inner_block)}</span>
        <span :if={several?(@commands, @ways)} class="cj-small">{one_at_a_time()}</span>
        <code :for={command <- @commands} class="cj-check-command">{command}</code>
        <div :for={way <- @ways} id={"#{@id}-#{way.id}"} class="cj-check-way">
          <strong>{way.title}</strong>
          <code :for={command <- way.commands} class="cj-check-command">{command}</code>
        </div>
      </div>
      <span class={["cj-mark px-2 py-0.5 text-xs", @kind]}>{@symbol} {@word}</span>
    </li>
    """
  end

  defp several?(commands, ways),
    do: Enum.any?([commands | Enum.map(ways, & &1.commands)], &match?([_, _ | _], &1))

  defp steps,
    do: [
      gettext("Check the system"),
      gettext("Create the first network"),
      gettext("Name its administrator")
    ]

  defp network_steps,
    do: [
      pgettext("network onboarding step", "Connect your agent"),
      pgettext("network onboarding step", "Invite your team")
    ]

  defp sign_up_steps(credit) do
    key = if credit, do: [], else: [pgettext("sign-up step", "The AI key")]

    [
      pgettext("sign-up step", "Your e-mail"),
      pgettext("sign-up step", "Your account"),
      pgettext("sign-up step", "Your network")
    ] ++ key ++ [pgettext("sign-up step", "The mail (optional)")]
  end

  defp position(step, total) when step > total, do: gettext("Installation finished")
  defp position(step, total), do: gettext("Step %{step} of %{total}", step: step, total: total)

  defp network_state(1, 2, false), do: "pending"
  defp network_state(number, step, _agent?), do: state(number, step)

  defp state(number, step) when number < step, do: "done"
  defp state(step, step), do: "now"
  defp state(_, _), do: "pending"

  defp state_word("done"), do: pgettext("onboarding step", "Done")
  defp state_word("now"), do: pgettext("onboarding step", "Now")
  defp state_word("pending"), do: pgettext("onboarding step", "Pending")

  defp mark(:ok), do: {"✓", pgettext("system check", "Correct"), "cj-active"}
  defp mark(:warning), do: {"!", pgettext("system check", "Warning"), "cj-warn"}
  defp mark(:blocked), do: {"!", pgettext("system check", "Error"), "cj-error"}
  defp mark(:checking), do: {"…", pgettext("system check", "Checking"), "cj-todo"}
end
