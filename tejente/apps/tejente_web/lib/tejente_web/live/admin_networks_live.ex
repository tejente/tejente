defmodule TejenteWeb.AdminNetworksLive do
  @moduledoc """
  Administration of networks (WB15, mock-up `docs/design/AdminRedes.html`): the instance admin lists,
  creates, suspends, resumes, exports and deletes networks and adds members: an existing account is
  added at once, an e-mail without an account gets an invitation (AUTH11). It lives outside
  `/n/:network` and has no way to a network's claims: the admin has no membership (ADR-032).
  Every action is a use case of `networks` that authorizes the actor itself.
  """
  use TejenteWeb, :live_view

  alias Tejente.Accounts.Users.Application.FindUserIdByEmail
  alias Tejente.Networks.Memberships.Application.{AddMember, CreateInvitation}
  alias TejenteWeb.{Cajetin, InvitationLink}

  alias Tejente.Networks.Networks.Application.{
    CreateNetwork,
    DeleteNetwork,
    ListNetworks,
    ResumeNetwork,
    SuspendNetwork
  }

  @impl true
  def mount(_params, _session, socket),
    do:
      {:ok,
       socket
       |> assign(
         page_title: gettext("Manage networks"),
         info: nil,
         error: nil,
         deleting: nil,
         invited: nil
       )
       |> load()}

  defp load(socket) do
    {:ok, networks} = ListNetworks.run(%{actor: socket.assigns.current_actor})
    assign(socket, :networks, networks)
  end

  @impl true
  def handle_event(
        "create",
        %{"create" => %{"id" => id, "name" => name, "areas" => areas}},
        socket
      ) do
    with {:ok, settings} <- settings(areas),
         {:ok, _} <-
           CreateNetwork.run(%{actor: actor(socket), id: id, name: name, settings: settings}) do
      {:noreply, socket |> load() |> assign(info: gettext("Network created."), error: nil)}
    else
      {:error, :json} ->
        {:noreply, assign(socket, error: gettext("Not created: invalid JSON."), info: nil)}

      {:error, error} ->
        {:noreply,
         assign(socket,
           error: gettext("Not created: %{reason}", reason: describe(error)),
           info: nil
         )}
    end
  end

  def handle_event("suspend", %{"id" => id}, socket),
    do: lifecycle(socket, SuspendNetwork, id, gettext("Network suspended."))

  def handle_event("resume", %{"id" => id}, socket),
    do: lifecycle(socket, ResumeNetwork, id, gettext("Network resumed."))

  def handle_event("ask_delete", %{"id" => id}, socket),
    do: {:noreply, assign(socket, deleting: id, error: nil, info: nil)}

  def handle_event("cancel_delete", _params, socket),
    do: {:noreply, assign(socket, :deleting, nil)}

  def handle_event(
        "delete",
        %{"delete" => %{"confirm" => confirm}},
        %{assigns: %{deleting: id}} = socket
      ) do
    if String.trim(confirm) == id do
      socket
      |> assign(:deleting, nil)
      |> lifecycle(DeleteNetwork, id, gettext("Network deleted."))
      |> then(& &1)
    else
      {:noreply,
       assign(socket, error: gettext("Type the network identifier to confirm."), info: nil)}
    end
  end

  # The account is found by its e-mail (instance admin only); the member then enters with the name and roles given.
  def handle_event("add_member", %{"member" => m}, socket) do
    with {:ok, user_id} <- FindUserIdByEmail.run(%{actor: actor(socket), email: m["email"]}),
         :ok <- AddMember.run(member_input(socket, m, user_id)) do
      {:noreply,
       socket |> load() |> assign(info: gettext("Member added."), error: nil, invited: nil)}
    else
      {:error, {:not_found, _, _}} ->
        invite(socket, m)

      {:error, error} ->
        {:noreply,
         assign(socket,
           error: gettext("Not added: %{reason}", reason: describe(error)),
           info: nil,
           invited: nil
         )}
    end
  end

  # No account with that e-mail: accounts come only from invitations, so the network invites it.
  defp invite(socket, m) do
    input = socket |> member_input(m, nil) |> Map.delete(:user_id) |> Map.put(:email, m["email"])

    case CreateInvitation.run(input) do
      {:ok, %{invitation: invitation, token: token}} ->
        name =
          Enum.find_value(
            socket.assigns.networks,
            m["network"],
            &(&1.id == m["network"] && &1.name)
          )

        {:noreply,
         socket
         |> load()
         |> assign(
           invited: InvitationLink.deliver(invitation, token, name),
           info: nil,
           error: nil
         )}

      {:error, error} ->
        {:noreply,
         assign(socket,
           error: gettext("Not invited: %{reason}", reason: describe(error)),
           info: nil,
           invited: nil
         )}
    end
  end

  defp member_input(socket, m, user_id) do
    %{
      actor: actor(socket),
      network: m["network"],
      user_id: user_id,
      actor_id: String.trim(m["actor_id"] || ""),
      kind: if(m["kind"] == "agent", do: :agent, else: :person),
      roles: (m["roles"] || "") |> String.split(",", trim: true) |> Enum.map(&String.trim/1),
      admin: m["admin"] == "true"
    }
  end

  defp lifecycle(socket, use_case, id, done) do
    case use_case.run(%{actor: actor(socket), id: id}) do
      {:ok, _} ->
        {:noreply, socket |> load() |> assign(info: done, error: nil)}

      {:error, error} ->
        {:noreply,
         assign(socket,
           error: gettext("It could not be done: %{reason}", reason: describe(error)),
           info: nil
         )}
    end
  end

  defp actor(socket), do: socket.assigns.current_actor

  # `network.json`: either the areas list or an object with `areas`.
  defp settings(""), do: {:ok, %{}}

  defp settings(text) do
    case JSON.decode(text) do
      {:ok, areas} when is_list(areas) -> {:ok, %{areas: areas}}
      {:ok, %{"areas" => areas}} -> {:ok, %{areas: areas}}
      _ -> {:error, :json}
    end
  end

  defp describe({:role_not_in_catalog, roles}),
    do:
      gettext(
        "%{roles} is not in the network's role catalog: create it first under Roles.",
        roles: Enum.join(roles, ", ")
      )

  defp describe({:already_exists, _, id}), do: gettext("“%{id}” already exists.", id: id)

  defp describe({:invalid, _, field}),
    do:
      gettext("the field %{field} is not valid (use lowercase letters, numbers and hyphens).",
        field: field
      )

  defp describe({:not_found, _, id}), do: gettext("“%{id}” was not found.", id: id)
  defp describe({:network_deleted, id}), do: gettext("“%{id}” has been deleted.", id: id)
  # AUTH21: only the instance admin adds members here
  defp describe(:account_not_eligible),
    do:
      gettext(
        "that account has a role on the platform, so it cannot be a member of a network: whoever needs both uses two accounts."
      )

  defp describe(:actor_taken), do: gettext("that name is already in use in the network.")

  defp describe(:actor_reserved),
    do: gettext("that name was used by someone who has left the network.")

  defp describe({:forbidden, _}), do: gettext("you are not allowed.")
  defp describe(_), do: gettext("check the data and try again.")

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.access flash={@flash} current_actor={@current_actor} width={:wide}>
      <Cajetin.page_header
        title={gettext("Networks of the instance")}
        intro={
          gettext(
            "Create and pause networks. This screen does not read claims: administration belongs to no network."
          )
        }
      />
      <Cajetin.notice kind={:warn}>
        {gettext(
          "Networks are created and paused here. This screen does not read claims: administration belongs to no network."
        )}
      </Cajetin.notice>
      <Cajetin.notice :if={@info} kind={:ok}>✓ {@info}</Cajetin.notice>
      <Cajetin.notice :if={@error} kind={:error}>! {@error}</Cajetin.notice>
      <section :if={@invited} id="invited" class="cj-card cj-pad cj-stack">
        <Cajetin.notice kind={:ok}>
          ✓ {gettext(
            "Invitation created for %{email}: they had no account, they will create one when opening the link.",
            email: @invited.email
          )}
        </Cajetin.notice>
        <p :if={@invited.mail == :sent}>{gettext("We have e-mailed them the link.")}</p>
        <p :if={@invited.mail != :sent}>
          {gettext("It could not be sent by e-mail: pass them the link another way.")}
        </p>
        <div class="cj-field">
          <label for="invited_link">{gettext("Invitation link (shown once)")}</label>
          <input id="invited_link" readonly value={@invited.link} />
        </div>
      </section>

      <Cajetin.empty :if={@networks == []}>{gettext("There are no networks yet.")}</Cajetin.empty>
      <div :if={@networks != []} class="cj-table-wrap">
        <table class="cj-table">
          <thead>
            <tr>
              <th>{gettext("Network")}</th><th>{gettext("Status")}</th><th></th>
            </tr>
          </thead>
          <tbody>
            <tr :for={n <- @networks} data-network={n.id}>
              <td>
                <strong>{n.name}</strong><br /><span class="cj-label">{n.id}</span>
              </td>
              <td>
                <Cajetin.state_mark state={status(n.status)} />
                {ngettext("%{count} member", "%{count} members", n.members)}
              </td>
              <td>
                <span
                  :if={n.status != :deleted}
                  style="display: flex; flex-wrap: wrap; gap: 12px; padding: 8px"
                >
                  <.link id={"members-#{n.id}"} navigate={"/admin/networks/#{n.id}/members"}>
                    {gettext("Members")}
                  </.link>
                  ·
                  <.link id={"new-account-#{n.id}"} navigate={"/admin/networks/#{n.id}/accounts/new"}>
                    {gettext("Sign up with a password")}
                  </.link>
                  · <a href={"/admin/networks/#{n.id}/export"} download>{gettext("Export")}</a>
                  <button
                    :if={n.status == :active}
                    id={"suspend-#{n.id}"}
                    class="cj-btn cj-btn-quiet"
                    phx-click="suspend"
                    phx-value-id={n.id}
                  >
                    {gettext("Suspend")}
                  </button>
                  <button
                    :if={n.status == :suspended}
                    id={"resume-#{n.id}"}
                    class="cj-btn cj-btn-quiet"
                    phx-click="resume"
                    phx-value-id={n.id}
                  >
                    {gettext("Resume")}
                  </button>
                  <button
                    id={"delete-#{n.id}"}
                    class="cj-btn cj-btn-quiet"
                    phx-click="ask_delete"
                    phx-value-id={n.id}
                  >{gettext("Delete…")}</button>
                </span>
              </td>
            </tr>
          </tbody>
        </table>
      </div>

      <.form
        :if={@deleting}
        for={%{}}
        as={:delete}
        id="delete-form"
        phx-submit="delete"
        class="cj-card cj-pad"
      >
        <Cajetin.notice kind={:error}>
          ! {gettext(
            "Its configuration and its members are deleted and this cannot be undone. The name stays reserved."
          )}
        </Cajetin.notice>
        <Cajetin.field
          id="delete_confirm"
          name="delete[confirm]"
          label={gettext("Type “%{id}” to confirm", id: @deleting)}
        />
        <div style="display: flex; gap: 16px; margin-top: 12px">
          <Cajetin.button type="submit" danger>{gettext("Delete forever")}</Cajetin.button>
          <Cajetin.button type="button" quiet phx-click="cancel_delete">
            {gettext("Cancel")}
          </Cajetin.button>
        </div>
      </.form>

      <.form
        for={%{}}
        as={:create}
        id="create-form"
        phx-submit="create"
        class="cj-card cj-pad"
        style="display: flex; flex-direction: column; gap: 12px"
      >
        <h2 class="font-bold">{gettext("Create a network")}</h2>
        <Cajetin.field
          id="create_id"
          name="create[id]"
          label={gettext("Identifier (lowercase letters and hyphens)")}
        />
        <Cajetin.field id="create_name" name="create[name]" label={gettext("Name")} />
        <Cajetin.field
          id="create_areas"
          name="create[areas]"
          label={gettext("Areas and policies (JSON, like network.json; optional)")}
          type="textarea"
          rows="4"
        />
        <Cajetin.button type="submit">{gettext("Create network")}</Cajetin.button>
      </.form>

      <.form
        for={%{}}
        as={:member}
        id="member-form"
        phx-submit="add_member"
        class="cj-card cj-pad"
        style="display: flex; flex-direction: column; gap: 12px"
      >
        <h2 class="font-bold">{gettext("Add a member")}</h2>
        <div class="cj-field">
          <label for="member_network">{gettext("Network")}</label>
          <select id="member_network" name="member[network]">
            <option :for={n <- @networks} :if={n.status != :deleted} value={n.id}>{n.name}</option>
          </select>
        </div>
        <Cajetin.field
          id="member_email"
          name="member[email]"
          type="email"
          label={gettext("E-mail (without an account, they get an invitation)")}
        />
        <Cajetin.field
          id="member_actor"
          name="member[actor_id]"
          label={gettext("Name in the network (actor)")}
        />
        <div class="cj-field">
          <label for="member_kind">{gettext("Type")}</label>
          <select id="member_kind" name="member[kind]">
            <option value="person">{gettext("Person")}</option>
            <option value="agent">{gettext("Agent")}</option>
          </select>
        </div>
        <Cajetin.field
          id="member_roles"
          name="member[roles]"
          label={gettext("Roles (separated by commas)")}
        />
        <label style="font-weight: 700">
          <input type="hidden" name="member[admin]" value="false" />
          <input type="checkbox" name="member[admin]" value="true" style="width: auto; min-height: 0" />
          {gettext("Administers the network (the instance names the first one)")}
        </label>
        <Cajetin.button type="submit">{gettext("Add")}</Cajetin.button>
      </.form>
    </Layouts.access>
    """
  end

  defp status(:active), do: :active
  defp status(:suspended), do: :suspended
  defp status(_), do: :deleted
end
