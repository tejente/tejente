defmodule TejenteWeb.SetupHTML do
  @moduledoc """
  Step 3 of the onboarding when it is refused, the page of the code of the e-mail and the page after inviting
  (ON15, ON18, ON37).
  """
  use TejenteWeb, :html

  alias TejenteWeb.{Cajetin, Onboarding}

  def administrator(assigns) do
    ~H"""
    <Onboarding.shell flash={@flash} step={3} email={@email} return_to={~p"/setup"}>
      <Onboarding.administrator
        network={@network}
        who={@who}
        values={@values}
        errors={@errors}
        notice={@notice}
        confirm_email={@confirm_email}
      />
    </Onboarding.shell>
    """
  end

  def confirm(assigns) do
    ~H"""
    <Onboarding.shell
      flash={@flash}
      step={3}
      email={@email}
      return_to={~p"/setup/administrator/code"}
    >
      <Onboarding.confirm_email
        address={@address}
        request_id={@request_id}
        sent={@sent}
        values={@values}
        errors={@errors}
        notice={@notice}
      />
    </Onboarding.shell>
    """
  end

  def invited(assigns) do
    ~H"""
    <Onboarding.shell flash={@flash} step={4} email={@email}>
      <div>
        <h1 class="cj-page-title">
          {gettext("%{network} now has someone to administer it", network: @network.name)}
        </h1>
        <p class="cj-page-intro">
          {gettext(
            "Your part ends here. %{name} will see the network's first steps when they accept.",
            name: @name
          )}
        </p>
      </div>
      <%= case @sent.mail do %>
        <% :sent -> %>
          <Cajetin.notice kind={:ok}>
            ✓ {gettext("We have e-mailed the invitation to %{email}.", email: @sent.email)}
          </Cajetin.notice>
        <% :failed -> %>
          <%!-- AUTH22: with mail configured the instance never sees the link --%>
          <Cajetin.notice kind={:error}>
            ! {gettext(
              "The e-mail to %{email} could not be sent. In network management, withdraw the invitation and make another.",
              email: @sent.email
            )}
          </Cajetin.notice>
        <% :unavailable -> %>
          <Cajetin.notice>
            ! {gettext("Mail is not configured: send this link to %{name} yourself.", name: @name)}
          </Cajetin.notice>
          <div class="cj-field">
            <span class="cj-label">{gettext("Invitation for %{email}", email: @sent.email)}</span>
            <div class="cj-copy">
              <code id="invitation-link">{@sent.link.value}</code>
              <Cajetin.button
                id="copy-invitation"
                type="button"
                phx-click={JS.dispatch("tejente:copy", to: "#invitation-link")}
              >
                {gettext("Copy")}
              </Cajetin.button>
            </div>
            <p class="cj-small">
              {gettext("It works once and expires in 7 days. It will not be shown again.")}
            </p>
          </div>
      <% end %>
      <div class="cj-actions">
        <Cajetin.button id="setup-networks" href={~p"/admin/networks"}>
          {gettext("Go to network management")}
        </Cajetin.button>
      </div>
    </Onboarding.shell>
    """
  end
end
