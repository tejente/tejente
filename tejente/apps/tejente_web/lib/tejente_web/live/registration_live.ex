defmodule TejenteWeb.RegistrationLive do
  @moduledoc """
  The registration of the instance (OR1, OR2), for its accounts: whether strangers may create a network, what is
  missing for it, how many networks were born that way and their limits. The use cases check the permission again,
  with the actor as it is at that moment.
  """
  use TejenteWeb, :live_view

  alias Tejente.Networks.Networks.Application.{ChangeRegistration, GetRegistration}
  alias TejenteWeb.{Auth, Cajetin}

  @limits ~w(max_networks invitations_per_day storage_mb days)a

  @impl true
  def mount(_params, session, socket) do
    socket =
      assign(socket,
        page_title: gettext("Registration"),
        actor: Auth.actor_reader(session),
        info: nil,
        error: nil
      )

    {:ok, registration} = GetRegistration.run(%{actor: socket.assigns.current_actor})
    {:ok, shown(socket, registration)}
  end

  defp shown(socket, registration) do
    form = Map.new(@limits, &{to_string(&1), to_string(Map.fetch!(registration, &1))})
    assign(socket, registration: registration, form: form)
  end

  @impl true
  def handle_event("open", _params, socket),
    do: {:noreply, change(socket, %{open: true}, gettext("Registration is open."))}

  def handle_event("close", _params, socket),
    do: {:noreply, change(socket, %{open: false}, gettext("Registration is closed."))}

  def handle_event("save", %{"limits" => typed}, socket) do
    form = Map.merge(socket.assigns.form, Map.take(typed, Enum.map(@limits, &to_string/1)))
    changes = Map.new(@limits, &{&1, number(form[to_string(&1)])})
    {:noreply, socket |> assign(form: form) |> change(changes, gettext("Limits saved."))}
  end

  defp change(socket, changes, done) do
    case ChangeRegistration.run(Map.put(changes, :actor, socket.assigns.actor.())) do
      {:ok, registration} -> socket |> shown(registration) |> assign(info: done, error: nil)
      {:error, error} -> assign(socket, info: nil, error: describe(error))
    end
  end

  defp number(text) do
    case Integer.parse(String.trim(text)) do
      {number, ""} -> number
      _ -> nil
    end
  end

  defp describe({:not_ready, missing}),
    do: Enum.map_join(missing, " ", &missing_text/1)

  defp describe({:invalid, _, :max_networks}),
    do: gettext("The maximum of networks is a number from 1 to 10,000.")

  defp describe({:invalid, _, :invitations_per_day}),
    do: gettext("The invitations of a day are a number from 0 to 1,000.")

  defp describe({:invalid, _, :storage_mb}),
    do: gettext("The storage is a number of MB from 1 to 1,000,000.")

  defp describe({:invalid, _, :days}),
    do: gettext("The days are a number from 0 to 3,650.")

  defp describe({:forbidden, _}), do: gettext("You are not allowed to access this page.")
  defp describe(_other), do: gettext("It could not be saved.")

  defp missing_text(:mail),
    do: gettext("The instance has no mail, so it cannot check the address of whoever registers.")

  defp missing_text(:legal),
    do: gettext("The legal texts are not published: publish them in Settings > Legal texts.")

  defp state(%{open: false}), do: :closed
  defp state(%{missing: []}), do: :open
  defp state(_registration), do: :stopped

  defp state_text(:closed), do: gettext("closed: accounts come from invitations")
  defp state_text(:open), do: gettext("open: anybody can create an account and a network")
  defp state_text(:stopped), do: gettext("closed for now: something it needs is missing")

  @impl true
  def render(assigns) do
    assigns = assign(assigns, state: state(assigns.registration))

    ~H"""
    <Layouts.instance flash={@flash} active={:settings} {header_assigns(assigns)}>
      <p class="cj-label">
        <.link id="back" navigate={~p"/admin/settings"}>{gettext("← Settings")}</.link>
      </p>
      <Cajetin.page_header
        title={gettext("Registration")}
        intro={
          gettext(
            "Whether anybody can create an account and a network of their own on this instance. They pay the AI with their own OpenRouter key."
          )
        }
      />
      <Cajetin.notice :if={@info} id="registration-info" kind={:ok}>✓ {@info}</Cajetin.notice>
      <Cajetin.notice :if={@error} id="registration-error" kind={:error}>! {@error}</Cajetin.notice>

      <section class="cj-card" aria-labelledby="state-title">
        <div class="cj-pad cj-stack">
          <h2 id="state-title" class="font-bold">{gettext("Now")}</h2>
          <p id="registration-state">
            <span class={[
              "cj-mark px-2 py-0.5 text-xs",
              if(@state == :stopped, do: "cj-warn", else: "cj-ok")
            ]}>
              {if @state == :stopped, do: "!", else: "✓"} {state_text(@state)}
            </span>
          </p>
          <p id="registration-networks" class="cj-small">
            {gettext("Networks created this way: %{count} of %{max}.",
              count: @registration.networks,
              max: @registration.max_networks
            )}
          </p>
          <div :if={@registration.missing != []} id="registration-missing">
            <Cajetin.notice>
              ! {gettext("To open it:")} {describe({:not_ready, @registration.missing})}
            </Cajetin.notice>
            <p :if={:legal in @registration.missing} class="cj-small">
              <.link id="publish-legal" navigate={~p"/admin/settings/legal"}>
                {gettext("Publish the legal texts")}
              </.link>
            </p>
          </div>
          <div class="cj-actions">
            <Cajetin.button
              :if={!@registration.open}
              id="open-registration"
              type="button"
              phx-click="open"
              disabled={@registration.missing != []}
              data-confirm={
                gettext("Anybody will be able to create an account and a network here. Open it?")
              }
            >
              {gettext("Open registration")}
            </Cajetin.button>
            <Cajetin.button
              :if={@registration.open}
              id="close-registration"
              type="button"
              quiet
              phx-click="close"
            >
              {gettext("Close registration")}
            </Cajetin.button>
          </div>
        </div>
      </section>

      <form id="registration-limits" phx-submit="save">
        <section class="cj-card cj-pad cj-stack">
          <h2 class="font-bold">{gettext("Limits")}</h2>
          <p class="cj-small">
            {gettext(
              "They apply only to the networks created this way, also to those that already exist, except the days."
            )}
          </p>
          <Cajetin.field
            id="limits_max_networks"
            name="limits[max_networks]"
            label={gettext("Maximum of networks")}
            value={@form["max_networks"]}
            inputmode="numeric"
            maxlength="5"
          />
          <Cajetin.field
            id="limits_invitations_per_day"
            name="limits[invitations_per_day]"
            label={gettext("Invitations a day of each network")}
            value={@form["invitations_per_day"]}
            inputmode="numeric"
            maxlength="4"
          />
          <Cajetin.field
            id="limits_storage_mb"
            name="limits[storage_mb]"
            label={gettext("MB of files of each network")}
            value={@form["storage_mb"]}
            inputmode="numeric"
            maxlength="7"
          />
          <div>
            <Cajetin.field
              id="limits_days"
              name="limits[days]"
              label={gettext("Days each new network lasts (0: it does not end)")}
              value={@form["days"]}
              inputmode="numeric"
              maxlength="4"
              describedby="limits_days_hint"
            />
            <p id="limits_days_hint" class="cj-hint cj-muted">
              {gettext(
                "Then it is deleted, with the account that created it. Its administrators are told 7 days and 1 day before. It does not change the networks that already exist: put their date in Networks."
              )}
            </p>
          </div>
          <div class="cj-actions">
            <Cajetin.button type="submit">{gettext("Save the limits")}</Cajetin.button>
          </div>
        </section>
      </form>
    </Layouts.instance>
    """
  end
end
