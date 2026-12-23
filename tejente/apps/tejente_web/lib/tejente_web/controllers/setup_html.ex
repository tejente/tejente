defmodule TejenteWeb.SetupHTML do
  @moduledoc "Step 3 of the onboarding when it is refused, and the page after inviting (ON15, ON18)."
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
      <%= if @sent.mail == :sent do %>
        <Cajetin.notice kind={:ok}>
          ✓ {gettext("We have e-mailed the invitation to %{email}.", email: @sent.email)}
        </Cajetin.notice>
      <% else %>
        <Cajetin.notice>! {not_sent(@sent.mail, @name)}</Cajetin.notice>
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

  defp not_sent(:unavailable, name),
    do: gettext("Mail is not configured: send this link to %{name} yourself.", name: name)

  defp not_sent(:failed, name),
    do: gettext("The e-mail could not be sent: send this link to %{name} yourself.", name: name)
end
