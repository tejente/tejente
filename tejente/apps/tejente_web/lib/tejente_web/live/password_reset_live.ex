defmodule TejenteWeb.PasswordResetLive do
  @moduledoc """
  AUTH15 (mock-up `RestablecerClave`): an admin resets the password of a member who lost it. It gives a new
  temporary password, shown once, closes their sessions and, only if asked, disconnects their agents. A
  network admin can reset only a person who belongs to no other network: the screen says so before offering
  anything, and `accounts` refuses it again (`/n/:network/members/:actor/reset`; AUTH22: not the instance
  account).
  """
  use TejenteWeb, :live_view

  alias Tejente.Networks.Memberships.Application.{ListDirectory, ListMembers}
  alias TejenteWeb.{AccountsAdmin, AccountsAdminHTML, Cajetin, Directory}

  @impl true
  def mount(%{"network" => network, "actor" => actor_id}, _session, socket) do
    actor = socket.assigns.current_actor

    socket =
      assign(socket,
        page_title: gettext("Reset the password"),
        network: network,
        actor_id: actor_id,
        error: nil,
        result: nil
      )

    case AccountsAdmin.preview(actor, network, actor_id) do
      {:ok, preview} ->
        {:ok, assign(socket, preview: preview, person: person(actor, network, actor_id))}

      {:error, _} ->
        {:ok, assign(socket, preview: nil, person: nil)}
    end
  end

  # What the admin of the network knows about the person.
  defp person(actor, network, actor_id) do
    input = %{actor: actor, network: network}

    member =
      with {:ok, members} <- ListMembers.run(input),
           %{} = m <- Enum.find(members, &(&1.actor_id == actor_id)),
           do: m,
           else: (_ -> nil)

    email =
      with {:ok, directory} <- ListDirectory.run(input),
           %{user_id: id} <- Enum.find(directory.members, &(&1.actor_id == actor_id)),
           do: Directory.emails(directory.members)[id],
           else: (_ -> nil)

    %{roles: (member && member.roles) || [], email: email}
  end

  @impl true
  def handle_info(_message, socket), do: {:noreply, socket}

  @impl true
  def handle_event("reset", %{"reset" => %{"agents" => agents}}, socket) do
    %{current_actor: actor, network: network, actor_id: actor_id} = socket.assigns

    case AccountsAdmin.reset(actor, network, actor_id, agents == "true") do
      {:ok, result} ->
        {:noreply,
         assign(socket,
           error: nil,
           result: %{
             password: result.temporary_password,
             agents: result.agents_revoked,
             message:
               AccountsAdminHTML.message(
                 socket.assigns.person.email || actor_id,
                 result.temporary_password
               )
           }
         )}

      {:error, {:forbidden, :user_in_other_networks}} ->
        {:noreply, assign(socket, error: other_networks())}

      {:error, {:forbidden, :instance_account}} ->
        {:noreply,
         assign(socket,
           error:
             gettext(
               "You cannot reset this password: the account has a role on the instance. Its owner recovers it by e-mail, with “Forgot it?” on the sign-in page."
             )
         )}

      {:error, _other} ->
        {:noreply, assign(socket, error: gettext("The password could not be reset."))}
    end
  end

  defp other_networks,
    do:
      gettext(
        "You cannot reset this password: they are also in other networks. They recover it by e-mail, with “Forgot it?” on the sign-in page; without mail configured, it has to be configured first."
      )

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.net flash={@flash} active={:admin} {TejenteWeb.NetScope.net_assigns(assigns)}>
      <.link navigate={back(@network)}>{gettext("← Administer · Members")}</.link>

      <div :if={!@preview} id="not-found">
        <Cajetin.page_header title={gettext("You cannot find that person")} />
        <Cajetin.notice kind={:warn}>
          – {gettext(
            "They may not be a member of this network or you may not be able to reset their password."
          )}
        </Cajetin.notice>
      </div>

      <div :if={@preview}>
        <Cajetin.page_header
          title={gettext("Reset the password")}
          intro={
            gettext(
              "For whoever forgot it. They will receive a temporary password and choose their own when they sign in."
            )
          }
        />
        <Cajetin.notice :if={@error} kind={:error}>! {@error}</Cajetin.notice>

        <section class="cj-card">
          <div id="person" class="cj-pad">
            <div class="cj-label">{gettext("Person")}</div>
            <strong>{@actor_id}</strong>
            <div :if={@person.email} class="cj-small">{@person.email}</div>
            <div :if={@person.roles != []} class="cj-small">
              {gettext("Roles")}: {Enum.map_join(@person.roles, ", ", &Layouts.role_label([&1]))}
            </div>
          </div>

          <Cajetin.notice :if={!@preview.can_reset} kind={:warn}>
            ○ {other_networks()}
          </Cajetin.notice>

          <.form
            :if={@preview.can_reset && !@result}
            for={%{}}
            as={:reset}
            id="reset-form"
            phx-submit="reset"
            class="cj-pad cj-stack"
          >
            <p class="font-bold">{gettext("When you reset it")}</p>
            <ul class="cj-list">
              <li>{gettext("Their current password stops working.")}</li>
              <li>{gettext("Their open browser sessions are closed.")}</li>
              <li>{gettext("Their agents stay connected, unless you tick otherwise.")}</li>
            </ul>
            <label class="cj-choice">
              <input type="hidden" name="reset[agents]" value="false" />
              <input type="checkbox" name="reset[agents]" value="true" />
              <span>
                <strong>{gettext("Also disconnect their agents")}</strong><br />
                <span class="cj-small">
                  {gettext(
                    "Do it if you think someone else has used their account: their keys and connections are revoked."
                  )}
                </span>
              </span>
            </label>
            <div class="cj-row">
              <Cajetin.button type="submit">{gettext("Reset")}</Cajetin.button>
              <.link navigate={back(@network)}>{gettext("Cancel")}</.link>
            </div>
          </.form>

          <div :if={@result} id="result" class="cj-pad cj-stack">
            <Cajetin.notice kind={:ok}>
              ✓ {if @result.agents,
                do: gettext("Password reset, sessions closed and agents disconnected."),
                else: gettext("Password reset and sessions closed. Their agents stay connected.")}
            </Cajetin.notice>
            <AccountsAdminHTML.handover message={@result.message} password={@result.password} />
            <.link navigate={back(@network)}>{gettext("Back to Members")}</.link>
          </div>
        </section>
        <p class="cj-small">
          {gettext(
            "The history records who reset it and when, never the password. With e-mail configured, each person will be able to recover it by themselves."
          )}
        </p>
      </div>
    </Layouts.net>
    """
  end

  defp back(network), do: "/n/#{network}/admin?tab=members"
end
