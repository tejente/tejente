defmodule TejenteWeb.AdminHub.RolesTab do
  @moduledoc """
  The role catalog of a network, for its admin (RO1, RO7, AH1; the Roles tab of the admin hub): every role with what it
  does (people, areas, delegations) and the form that creates a new one on the same screen. The id comes from
  the name and never changes. Each use case checks that the caller administers the network.
  """
  use TejenteWeb, :live_component

  alias Tejente.Networks.Roles.Application.{CreateRole, ListRoles}
  alias TejenteWeb.{Cajetin, RoleErrors, RolesAdmin}

  @impl true
  def update(assigns, socket) do
    socket = assign(socket, assigns)

    socket =
      if Map.has_key?(socket.assigns, :roles),
        do: socket,
        else: assign(socket, info: nil, error: nil, form: blank())

    {:ok, load(socket)}
  end

  defp blank, do: %{"name" => "", "description" => ""}

  defp load(socket) do
    {:ok, roles} = ListRoles.run(base(socket))
    assign(socket, roles: roles)
  end

  defp base(socket),
    do: %{actor: RolesAdmin.acting(socket.assigns.current_actor), network: socket.assigns.network}

  @impl true
  def handle_event("create", %{"role" => f}, socket) do
    input = Map.merge(base(socket), %{name: f["name"], description: f["description"]})

    case CreateRole.run(input) do
      {:ok, role} ->
        {:noreply,
         socket
         |> load()
         |> assign(info: gettext("Role created: %{id}.", id: role.id), error: nil, form: blank())}

      {:error, error} ->
        {:noreply, assign(socket, error: describe(error, socket), info: nil, form: f)}
    end
  end

  defp describe({:forbidden, _}, _socket),
    do: gettext("You are not allowed to administer this network.")

  defp describe(error, _socket),
    do: RoleErrors.describe(error) || gettext("The action could not be completed.")

  @impl true
  def render(assigns) do
    ~H"""
    <div id="roles">
      <Cajetin.page_header
        level={2}
        title={gettext("Roles of the network")}
        intro={
          gettext(
            "The roles people can have and that areas answer to. Only the ones listed here can be given."
          )
        }
      />
      <Cajetin.notice :if={@info} kind={:ok}>✓ {@info}</Cajetin.notice>
      <Cajetin.notice :if={@error} kind={:error}>! {@error}</Cajetin.notice>

      <div class="cj-table-wrap">
        <table class="cj-table">
          <thead>
            <tr>
              <th>{gettext("Role")}</th>
              <th>{gettext("Who holds it")}</th>
              <th>{gettext("What it answers for")}</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={r <- @roles} data-role={r.id}>
              <td>
                <.link navigate={"/n/#{@network}/roles/#{String.replace_prefix(r.id, "role:", "")}"}>
                  <strong>{r.name}</strong>
                </.link>
                <span class="cj-label">{r.id}</span>
                <span :if={r.state == :archived} class="cj-label">· {gettext("archived")}</span>
                <span :if={r.description}><br />{r.description}</span>
              </td>
              <td>
                {ngettext("%{count} person", "%{count} people", r.holders)}
                <span :if={r.invitations > 0} class="cj-label">
                  · {ngettext("%{count} open invitation", "%{count} open invitations", r.invitations)}
                </span>
              </td>
              <td>
                {ngettext(
                  "answers for %{count} area",
                  "answers for %{count} areas",
                  r.owned + r.stewarded
                )}
                <span :if={r.delegated > 0} class="cj-label">
                  · {ngettext(
                    "delegated in %{count} area",
                    "delegated in %{count} areas",
                    r.delegated
                  )}
                </span>
                <span :if={r.holders == 0 and r.owned + r.stewarded > 0} class="cj-label">
                  · ○ {gettext("nobody holds it")}
                </span>
              </td>
            </tr>
          </tbody>
        </table>
      </div>
      <Cajetin.empty :if={@roles == []}>{gettext("There are no roles yet.")}</Cajetin.empty>

      <.form
        :if={!@read_only}
        for={%{}}
        as={:role}
        id="role-form"
        phx-submit="create"
        phx-target={@myself}
        class="cj-card cj-pad"
        style="display: flex; flex-direction: column; gap: 16px"
      >
        <h2 class="font-bold">{gettext("Create a role")}</h2>
        <Cajetin.notice kind={:warn}>
          ○ {gettext(
            "The identifier (role:…) comes from the name and does not change afterwards: it is the one areas, history and agent keys use."
          )}
        </Cajetin.notice>
        <Cajetin.field
          id="role_name"
          name="role[name]"
          label={gettext("Name")}
          value={@form["name"]}
          maxlength="60"
        />
        <div class="cj-field">
          <label for="role_description">{gettext("What it is for (optional)")}</label>
          <textarea id="role_description" name="role[description]" rows="3" maxlength="500">{@form["description"]}</textarea>
        </div>
        <div>
          <Cajetin.button type="submit">{gettext("Create role")}</Cajetin.button>
        </div>
      </.form>
      <p :if={@read_only} class="cj-label">{gettext("The network is suspended: read only.")}</p>
    </div>
    """
  end
end
