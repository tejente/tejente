defmodule TejenteWeb.RoleLive do
  @moduledoc """
  One role of the catalog, for its admin (RO1, RO7, RO8; mock-up `EditarRol`): rename and describe it (its id
  never changes), who holds it with add and remove, the areas it answers for (marking one replaces the role that
  answers for it now), a warning when areas answer to a role nobody holds, and delete. Every change is a use
  case of `networks`, which checks that the caller administers the network. The matrix (level by area and
  visibility, RP11) is read only here: it is edited through MCP. An archived role is read only altogether.
  """
  use TejenteWeb, :live_view

  alias Tejente.Networks.Memberships.Application.{ListMembers, UpdateMember}
  alias Tejente.Networks.Networks.Application.LoadNetworkConfig
  alias Tejente.Networks.Roles.Application.{DeleteRole, GetRole, UpdateRole}
  alias Tejente.Networks.Settings.Application.UpdateArea
  alias TejenteWeb.{Cajetin, RoleErrors, RolesAdmin}

  @impl true
  def mount(%{"slug" => slug}, _session, socket) do
    socket = assign(socket, role_id: "role:" <> slug, info: nil, error: nil, deleting: false)

    case load(socket) do
      {:ok, socket} ->
        {:ok, assign(socket, page_title: socket.assigns.role.name)}

      :gone ->
        {:ok,
         socket
         |> put_flash(:error, gettext("That role is not in the catalog."))
         |> push_navigate(to: "/n/#{socket.assigns.network}/admin?tab=roles")}
    end
  end

  defp load(socket) do
    case GetRole.run(Map.put(base(socket), :role_id, socket.assigns.role_id)) do
      {:ok, page} ->
        {:ok, members} = ListMembers.run(base(socket))
        {:ok, config} = LoadNetworkConfig.run(socket.assigns.network)

        {:ok,
         assign(socket,
           role: page.role,
           archived: page.card.state == :archived,
           matrix: page.matrix,
           holders: page.holders,
           role_areas: Map.new(page.areas, &{&1.id, &1}),
           without_holders: page.without_holders,
           orphaned: for(a <- page.areas, a.owner or a.steward, do: a.id),
           candidates:
             Enum.reject(
               members,
               &(&1.actor_id in Enum.map(page.holders, fn h -> h.actor_id end))
             ),
           areas: config.areas,
           version: config.version
         )}

      {:error, {:not_found, _, _}} ->
        :gone

      {:error, error} ->
        {:ok, assign(socket, error: describe(error, socket))}
    end
  end

  defp base(socket),
    do: %{actor: RolesAdmin.acting(socket.assigns.current_actor), network: socket.assigns.network}

  # Members change roles with the screen's own actor, as on the members screen: `UpdateMember` checks the admin.
  defp member_base(socket),
    do: %{actor: socket.assigns.current_actor, network: socket.assigns.network}

  @impl true
  def handle_info({:domain_event, _}, socket), do: {:noreply, reload(socket)}
  def handle_info({:network_changed, _}, socket), do: {:noreply, reload(socket)}
  def handle_info(_message, socket), do: {:noreply, socket}

  defp reload(socket) do
    case load(socket) do
      {:ok, socket} ->
        socket

      :gone ->
        socket
        |> put_flash(:error, gettext("That role is no longer in the catalog."))
        |> push_navigate(to: "/n/#{socket.assigns.network}/admin?tab=roles")
    end
  end

  @impl true
  def handle_event("update", %{"role" => f}, socket) do
    input =
      Map.merge(base(socket), %{
        role_id: socket.assigns.role_id,
        name: f["name"],
        description: f["description"]
      })

    case UpdateRole.run(input) do
      {:ok, role} ->
        {:noreply,
         socket
         |> reload()
         |> assign(
           page_title: role.name,
           info:
             gettext("Saved. Whoever gains or loses the role notices it on their next action."),
           error: nil
         )}

      {:error, error} ->
        {:noreply, assign(socket, error: describe(error, socket), info: nil)}
    end
  end

  def handle_event("add_holder", %{"holder" => %{"actor" => actor_id}}, socket)
      when actor_id != "" do
    change_holder(
      socket,
      actor_id,
      %{add_roles: [socket.assigns.role_id]},
      gettext("Role given to %{id}.", id: actor_id)
    )
  end

  def handle_event("add_holder", _params, socket), do: {:noreply, socket}

  def handle_event("remove_holder", %{"actor" => actor_id}, socket),
    do:
      change_holder(
        socket,
        actor_id,
        %{remove_roles: [socket.assigns.role_id]},
        gettext("Role taken from %{id}.", id: actor_id)
      )

  def handle_event("answer", %{"area" => area_id}, socket) do
    input =
      Map.merge(base_for_areas(socket), %{
        area_id: area_id,
        changes: %{"owner" => socket.assigns.role_id},
        version: socket.assigns.version
      })

    case UpdateArea.run(input) do
      {:ok, _} ->
        {:noreply,
         socket
         |> reload()
         |> assign(info: gettext("“%{id}” now answers to this role.", id: area_id), error: nil)}

      {:error, :stale_settings} ->
        {:noreply,
         socket
         |> reload()
         |> assign(
           error: gettext("Someone changed the areas meanwhile: we have reloaded the page."),
           info: nil
         )}

      {:error, error} ->
        {:noreply, assign(socket, error: describe(error, socket), info: nil)}
    end
  end

  def handle_event("ask_delete", _params, socket),
    do: {:noreply, assign(socket, deleting: true, error: nil, info: nil)}

  def handle_event("cancel", _params, socket),
    do: {:noreply, assign(socket, deleting: false, error: nil)}

  def handle_event("delete", _params, socket) do
    case DeleteRole.run(Map.put(base(socket), :role_id, socket.assigns.role_id)) do
      :ok ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Role “%{name}” deleted.", name: socket.assigns.role.name))
         |> push_navigate(to: "/n/#{socket.assigns.network}/admin?tab=roles")}

      {:error, error} ->
        {:noreply, assign(socket, error: describe(error, socket), info: nil)}
    end
  end

  defp base_for_areas(socket), do: member_base(socket)

  defp change_holder(socket, actor_id, change, info) do
    input = Map.merge(member_base(socket), Map.put(change, :actor_id, actor_id))

    case UpdateMember.run(input) do
      {:ok, _} ->
        {:noreply, socket |> reload() |> assign(info: info, error: nil)}

      {:error, error} ->
        {:noreply, assign(socket, error: describe(error, socket), info: nil)}
    end
  end

  defp describe({:forbidden, _}, _socket),
    do: gettext("You are not allowed to administer this network.")

  defp describe({:not_found, :member, _}, _socket),
    do: gettext("That person is no longer a member.")

  defp describe(error, _socket),
    do: RoleErrors.describe(error) || gettext("The action could not be completed.")

  defp level_label(nil), do: gettext("No access")
  defp level_label("read"), do: pgettext("role level", "Read")
  defp level_label("propose"), do: pgettext("role level", "Propose")
  defp level_label("write"), do: pgettext("role level", "Write")
  defp level_label("decide"), do: pgettext("role level", "Decide")
  defp level_label("owner"), do: pgettext("role level", "Owner")

  defp visibility_label("invisible"), do: pgettext("area visibility", "Invisible")
  defp visibility_label("discoverable"), do: pgettext("area visibility", "Discoverable")
  defp visibility_label("open"), do: pgettext("area visibility", "Open")

  defp how(area, role_id, role_areas) do
    relation = role_areas[area["id"]]

    cond do
      area["owner"] == role_id -> :owner
      relation && relation.steward -> :steward
      relation && relation.delegated -> :delegated
      true -> :none
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.net flash={@flash} active={:admin} {net_assigns(assigns)}>
      <p class="cj-label">
        <.link navigate={"/n/#{@network}/admin?tab=roles"}>{gettext("← Administer · Roles")}</.link>
      </p>
      <Cajetin.page_header title={@role.name} intro={@role.id} />
      <Cajetin.notice :if={@info} kind={:ok}>✓ {@info}</Cajetin.notice>
      <Cajetin.notice :if={@error} kind={:error}>! {@error}</Cajetin.notice>
      <Cajetin.notice :if={@archived} kind={:warn}>
        <span id="archived-notice">
          ○ {gettext("This role is archived: it cannot be given or changed. Its history is kept.")}
        </span>
      </Cajetin.notice>
      <Cajetin.notice :if={@without_holders} kind={:warn}>
        <span id="orphan-warning">
          ○ {ngettext(
            "Nobody holds this role and %{count} area answers to it (%{areas}): its proposals have nobody to reach.",
            "Nobody holds this role and %{count} areas answer to it (%{areas}): their proposals have nobody to reach.",
            length(@orphaned),
            areas: Enum.join(@orphaned, ", ")
          )}
          {gettext("Give it to someone below.")}
        </span>
      </Cajetin.notice>

      <.form
        :if={!(@read_only or @archived)}
        for={%{}}
        as={:role}
        id="role-edit-form"
        phx-submit="update"
        class="cj-card cj-pad"
        style="display: flex; flex-direction: column; gap: 16px"
      >
        <h2 class="font-bold">{gettext("Role")}</h2>
        <Cajetin.field
          id="role_name"
          name="role[name]"
          label={gettext("Name")}
          value={@role.name}
          maxlength="60"
        />
        <div class="cj-field">
          <label for="role_description">{gettext("What it is for")}</label>
          <textarea id="role_description" name="role[description]" rows="3" maxlength="500">{@role.description}</textarea>
          <span class="cj-label">
            {gettext(
              "The identifier %{id} does not change: it is the one areas, history and agent keys use.",
              id: @role.id
            )}
          </span>
        </div>
        <div>
          <Cajetin.button type="submit">{gettext("Save changes")}</Cajetin.button>
        </div>
      </.form>

      <section
        class="cj-card cj-pad"
        id="holders"
        style="display: flex; flex-direction: column; gap: 8px"
      >
        <h2 class="font-bold">{gettext("Who holds it (%{count})", count: length(@holders))}</h2>
        <div
          :for={h <- @holders}
          data-holder={h.actor_id}
          style="display: flex; align-items: center; gap: 8px; flex-wrap: wrap"
        >
          <strong>{h.name}</strong>
          <span class="cj-label">{if h.kind == :agent, do: gettext("agent"), else: gettext("person")}</span>
          <button
            class="cj-btn cj-btn-quiet"
            id={"remove-holder-#{h.actor_id}"}
            phx-click="remove_holder"
            phx-value-actor={h.actor_id}
            disabled={@read_only or @archived}
            aria-label={gettext("Take %{role} from %{name}", role: @role.name, name: h.name)}
          >{gettext("× Remove")}</button>
        </div>
        <p :if={@holders == []} class="cj-label">{gettext("Nobody holds this role.")}</p>
        <.form
          :if={!(@read_only or @archived) and @candidates != []}
          for={%{}}
          as={:holder}
          id="holder-form"
          phx-submit="add_holder"
          style="display: flex; gap: 8px; flex-wrap: wrap; align-items: flex-end"
        >
          <div class="cj-field" style="flex: 1; min-width: 180px">
            <label for="holder_actor">{gettext("Give it to")}</label>
            <select id="holder_actor" name="holder[actor]">
              <option :for={m <- @candidates} value={m.actor_id}>{m.name}</option>
            </select>
          </div>
          <Cajetin.button type="submit">{gettext("Add")}</Cajetin.button>
        </.form>
      </section>

      <section
        class="cj-card cj-pad"
        id="areas"
        style="display: flex; flex-direction: column; gap: 8px"
      >
        <h2 class="font-bold">{gettext("Areas it answers for")}</h2>
        <p class="cj-label">
          {gettext(
            "Each area has a single responsible role. Marking one here replaces the role that answers for it now."
          )}
        </p>
        <div
          :for={a <- @areas}
          data-area={a["id"]}
          style="display: flex; align-items: center; gap: 8px; flex-wrap: wrap"
        >
          <strong>{a["id"]}</strong>
          <% relation = how(a, @role_id, @role_areas) %>
          <span :if={relation == :owner} class="cj-label">{gettext("Answers")}</span>
          <span :if={relation == :steward} class="cj-label">{gettext("Second in charge")}</span>
          <span :if={relation == :delegated} class="cj-label">{gettext("Delegate in this area")}</span>
          <span :if={relation != :owner} class="cj-label">
            · {gettext("now answered by %{role}", role: Layouts.role_label([a["owner"]]))}
          </span>
          <button
            :if={relation != :owner and !(@read_only or @archived)}
            class="cj-btn cj-btn-quiet"
            id={"answer-#{a["id"]}"}
            phx-click="answer"
            phx-value-area={a["id"]}
          >{gettext("Let this role answer")}</button>
        </div>
        <p :if={@areas == []} class="cj-label">{gettext("The network has no areas yet.")}</p>
      </section>

      <section
        class="cj-card cj-pad"
        id="matrix"
        style="display: flex; flex-direction: column; gap: 8px"
      >
        <h2 class="font-bold">{gettext("What it may do in each area")}</h2>
        <p class="cj-label">
          {gettext("Read only here: the levels and the visibility of areas are edited through MCP.")}
        </p>
        <div :if={@matrix != []} class="cj-table-wrap">
          <table class="cj-table">
            <thead>
              <tr>
                <th>{gettext("Area")}</th>
                <th>{gettext("Level")}</th>
                <th>{gettext("Visibility of the area")}</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={m <- @matrix} data-matrix-area={m.area}>
                <td><strong>{m.area}</strong></td>
                <td>{level_label(m.level)}</td>
                <td>
                  {visibility_label(m.visibility)}
                  <span :if={m.every_person_reads and m.visibility != "open"} class="cj-label">
                    · {gettext("every person reads it")}
                  </span>
                </td>
              </tr>
            </tbody>
          </table>
        </div>
        <p :if={@matrix == []} class="cj-label">{gettext("The network has no areas yet.")}</p>
      </section>

      <section
        :if={!(@read_only or @archived)}
        class="cj-card cj-pad"
        style="display: flex; flex-direction: column; gap: 12px"
      >
        <h2 class="font-bold">{gettext("Delete the role")}</h2>
        <p class="cj-label">
          {gettext(
            "Only a role nobody holds and no area answers to can be deleted. If you create it again with the same name, the same identifier comes back."
          )}
        </p>
        <div :if={!@deleting}>
          <Cajetin.button id="ask-delete" quiet phx-click="ask_delete">
            {gettext("Delete “%{name}”…", name: @role.name)}
          </Cajetin.button>
        </div>
        <.form
          :if={@deleting}
          for={%{}}
          id="delete-form"
          phx-submit="delete"
          style="display: flex; gap: 16px"
        >
          <Cajetin.button type="submit" danger>
            {gettext("Delete “%{name}”", name: @role.name)}
          </Cajetin.button>
          <Cajetin.button type="button" quiet phx-click="cancel">
            {gettext("Cancel")}
          </Cajetin.button>
        </.form>
      </section>
    </Layouts.net>
    """
  end
end
