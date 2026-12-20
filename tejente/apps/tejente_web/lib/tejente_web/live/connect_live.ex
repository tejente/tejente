defmodule TejenteWeb.ConnectLive do
  @moduledoc """
  F6b (CN1-CN6): the screen Conectar. One page for a person to connect an assistant to this network
  (client, then how it identifies, then what to install) and to see and disconnect the agents already
  connected: their keys and their OAuth connections.

  The method "correo" (OAuth) is offered only when the network is in the OAuth pilot; otherwise only a key.
  A key is created with a read, full or custom profile (AK1); its secret lives only in this socket, so it
  is shown once and a reload does not bring it back. The install lines are in `Connect.Clients`.
  """
  use TejenteWeb, :live_view

  alias Tejente.Accounts.ApiKeys.Application.{
    CreateApiKey,
    ListApiKeys,
    RevokeApiKey,
    UpdateApiKey
  }

  alias Tejente.Accounts.OAuth.{ListConnections, RevokeConnection}
  alias Tejente.Accounts.Users.Application.Roles
  alias Tejente.Networks.Memberships.Application.{ResolveMember, SetWakePreference}
  alias TejenteWeb.{ApiKeyProfiles, Cajetin, DomainErrorTranslator, Format, Uuid}
  alias TejenteWeb.Connect.Clients
  alias TejenteWeb.OAuth.Pilot

  @refresh_ms 30_000
  @expiries ~w(30 90 365)
  @empty %{
    "name" => "",
    "profile" => "read",
    "permissions" => [],
    "expires_in_days" => "90",
    "available_for_handoffs" => "false"
  }

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket), do: :timer.send_interval(@refresh_ms, :refresh)
    network = socket.assigns.network
    oauth? = Pilot.enabled?(network)
    client = if oauth?, do: "claude", else: "claude_code"

    {:ok,
     socket
     |> assign(
       page_title: gettext("Connect"),
       oauth?: oauth?,
       client: client,
       method: if(oauth?, do: :oauth, else: :key),
       new_key: nil,
       error: nil,
       editing: nil,
       mcp_url: mcp_url(network),
       grantable: grantable(socket.assigns.current_actor, socket.assigns.admin),
       wake: wake?(socket)
     )
     |> assign_form(Map.put(@empty, "name", default_name(client, socket.assigns)))
     |> load()}
  end

  @impl true
  def handle_event("pick_client", %{"client" => id}, socket) do
    if Clients.get(id) do
      {:noreply, socket |> pick_client(id) |> assign(error: nil)}
    else
      {:noreply, socket}
    end
  end

  def handle_event("pick_method", %{"method" => method}, socket) do
    method = if method == "oauth", do: :oauth, else: :key

    if method in available_methods(socket.assigns) and
         method in Clients.methods(socket.assigns.client) do
      {:noreply, assign(socket, method: method, error: nil)}
    else
      {:noreply, socket}
    end
  end

  def handle_event("toggle_wake", _params, socket) do
    wake = !socket.assigns.wake

    case SetWakePreference.run(%{
           actor: socket.assigns.current_actor,
           network: socket.assigns.network,
           wake: wake
         }) do
      :ok -> {:noreply, assign(socket, wake: wake, error: nil)}
      {:error, error} -> {:noreply, assign(socket, error: error_message(error))}
    end
  end

  def handle_event("validate", %{"key" => params}, socket),
    do: {:noreply, socket |> assign(error: nil) |> assign_form(params)}

  def handle_event("create", %{"key" => params}, socket) do
    profile = profile(params, socket.assigns.grantable)
    permissions = selected(params, profile)

    if permissions == [] and profile != "full" do
      {:noreply,
       socket |> assign(error: gettext("Choose at least one permission.")) |> assign_form(params)}
    else
      input = %{
        id: Uuid.generate(),
        name: params["name"],
        permissions: permissions,
        full: profile == "full",
        network: socket.assigns.network,
        expires_in_days: expires_in_days(params),
        available_for_handoffs: params["available_for_handoffs"] == "true",
        actor: socket.assigns.current_actor,
        admin_of: admin_of(socket)
      }

      case CreateApiKey.run(input) do
        {:ok, %{id: id, token: token}} ->
          {:noreply,
           socket
           |> assign(new_key: %{id: id, token: token}, error: nil)
           |> assign_form(
             Map.put(@empty, "name", default_name(socket.assigns.client, socket.assigns))
           )
           |> load()}

        {:error, error} ->
          {:noreply, socket |> assign(error: error_message(error)) |> assign_form(params)}
      end
    end
  end

  def handle_event("edit", %{"id" => id}, socket),
    do: {:noreply, assign(socket, editing: Enum.find(socket.assigns.keys, &(&1.id == id)))}

  def handle_event("cancel_edit", _params, socket),
    do: {:noreply, assign(socket, editing: nil)}

  def handle_event("save", %{"edit" => params}, %{assigns: %{editing: key}} = socket)
      when key != nil do
    input = %{
      actor: socket.assigns.current_actor,
      admin_of: admin_of(socket),
      id: key.id,
      name: params["name"],
      permissions: params["permissions"] || [],
      available_for_handoffs: params["available_for_handoffs"] == "true"
    }

    # a full key has no list to edit (AK1)
    input = if key.full, do: Map.delete(input, :permissions), else: input

    case UpdateApiKey.run(input) do
      :ok ->
        {:noreply,
         socket
         |> assign(editing: nil, error: nil)
         |> put_flash(:info, gettext("Key updated. The token does not change."))
         |> load()}

      {:error, error} ->
        {:noreply, assign(socket, error: error_message(error))}
    end
  end

  def handle_event("revoke", %{"id" => id}, socket) do
    case RevokeApiKey.run(%{id: id, actor: socket.assigns.current_actor}) do
      :ok ->
        {:noreply,
         socket
         |> update(:new_key, &if(&1 && &1.id == id, do: nil, else: &1))
         |> put_flash(:info, gettext("Key revoked."))
         |> load()}

      {:error, error} ->
        {:noreply, put_flash(socket, :error, error_message(error))}
    end
  end

  # An agent that came in through OAuth is disconnected on its own, whatever else the person has connected (OA8).
  def handle_event("revoke_oauth", %{"id" => id}, socket) do
    case RevokeConnection.run(%{user_id: socket.assigns.current_actor.id, connection_id: id}) do
      {:ok, %{client_name: name}} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("“%{name}” can no longer sign in.", name: name))
         |> load()}

      {:error, _not_found} ->
        {:noreply, put_flash(socket, :error, gettext("I cannot find that connection."))}
    end
  end

  @impl true
  def handle_info(:refresh, socket), do: {:noreply, load(socket)}

  # A new client keeps the secret already created; the name follows the client while it is still the default.
  defp pick_client(socket, id) do
    assigns = socket.assigns
    params = assigns.form.params

    name =
      if params["name"] in ["", default_name(assigns.client, assigns)],
        do: default_name(id, assigns),
        else: params["name"]

    method =
      cond do
        assigns.method in Clients.methods(id) and assigns.method in available_methods(assigns) ->
          assigns.method

        :oauth in Clients.methods(id) and assigns.oauth? ->
          :oauth

        true ->
          :key
      end

    socket |> assign(client: id, method: method) |> assign_form(Map.put(params, "name", name))
  end

  defp available_methods(%{oauth?: true}), do: [:oauth, :key]
  defp available_methods(_assigns), do: [:key]

  defp default_name(client, assigns) do
    "#{Clients.get(client).label} · #{assigns.network_name}"
  end

  defp expires_in_days(%{"expires_in_days" => days}) when days in @expiries,
    do: String.to_integer(days)

  defp expires_in_days(_params), do: 90

  defp assign_form(socket, params) do
    params = Map.merge(@empty, params)
    profile = profile(params, socket.assigns.grantable)
    selected = selected(params, profile)
    preview = %{permissions: selected, words: ApiKeyProfiles.words(selected)}

    assign(socket,
      form: to_form(params, as: :key),
      profile: profile,
      selected: selected,
      preview: preview
    )
  end

  defp load(socket) do
    {:ok, all} = ListApiKeys.run(%{actor: socket.assigns.current_actor, network: nil})
    {legacy, current} = Enum.split_with(all, &is_nil(&1.network_id))
    keys = Enum.filter(current, &(&1.network_id == socket.assigns.network))

    {:ok, connections} =
      ListConnections.run(%{
        user_id: socket.assigns.current_actor.id,
        network: socket.assigns.network
      })

    assign(socket, keys: keys, legacy_keys: legacy, connections: connections)
  end

  defp wake?(socket) do
    user_id = Tejente.Shared.Actor.principal_id(socket.assigns.current_actor)

    case ResolveMember.run(%{user_id: user_id, network: socket.assigns.network}) do
      {:ok, member} -> member.wake_on_handoff
      _ -> false
    end
  end

  defp admin_of(socket), do: if(socket.assigns.admin, do: socket.assigns.network)

  # Internal permissions (system actor only) are never offered. An admin of the network is also offered
  # what needs no role for them (SS14).
  defp grantable(%{permissions: :all}, _admin?), do: Roles.delegable_permissions()

  defp grantable(%{permissions: set}, admin?) do
    held = MapSet.to_list(set) -- Roles.internal_permissions()
    added = if admin?, do: Roles.network_admin_permissions(), else: []

    Enum.sort(Enum.uniq(held ++ added))
  end

  defp edit_groups(%{full: true}, _grantable), do: []
  defp edit_groups(_key, grantable), do: ApiKeyProfiles.groups(grantable)

  defp profile(%{"profile" => profile}, grantable) when profile in ["read", "full", "custom"] do
    if ApiKeyProfiles.available?(profile, grantable), do: profile, else: "custom"
  end

  defp profile(_params, _grantable), do: "read"

  defp selected(params, "custom"), do: params["permissions"] || []
  defp selected(_params, profile), do: ApiKeyProfiles.permissions(profile, false)

  defp error_message({:agent_name_taken, name}),
    do: gettext("You already have another available agent called “%{name}”.", name: name)

  defp error_message({:key_not_editable, _}),
    do: gettext("The key is revoked or expired: it cannot be edited.")

  defp error_message({:permissions_not_held, []}), do: gettext("Choose at least one permission.")

  defp error_message({:permissions_not_held, permissions}),
    do:
      gettext("You cannot give permissions you do not have: %{permissions}.",
        permissions: Enum.join(permissions, ", ")
      )

  defp error_message(error) do
    {_field, message} = DomainErrorTranslator.translate(error)
    message
  end

  # The keys and the connections of the person in one list, newest first.
  defp agents(keys, connections) do
    keys = Enum.map(keys, &%{kind: :key, id: &1.id, at: &1.inserted_at, data: &1})
    connections = Enum.map(connections, &%{kind: :oauth, id: &1.id, at: &1.inserted_at, data: &1})
    Enum.sort_by(keys ++ connections, & &1.at, {:desc, DateTime})
  end

  defp install(assigns) do
    token = assigns.new_key && assigns.new_key.token
    Clients.install(assigns.client, assigns.method, assigns.mcp_url, token, assigns.network)
  end

  defp key_step(assigns),
    do: if(assigns.method == :key and :key in Clients.methods(assigns.client), do: 3, else: nil)

  @impl true
  def render(assigns) do
    assigns =
      assign(assigns,
        clients: Clients.all(),
        client_info: Clients.get(assigns.client),
        install: install(assigns),
        key_step: key_step(assigns),
        agents: agents(assigns.keys, assigns.connections)
      )

    ~H"""
    <Layouts.net flash={@flash} active={:connect} {net_assigns(assigns)}>
      <Cajetin.page_header
        title={gettext("Connect your agent")}
        intro={
          gettext(
            "Ask and contribute from the assistant you already use. It will never see more than you in %{network}.",
            network: @network_name
          )
        }
      />
      <Cajetin.notice :if={@read_only} kind={:warn}>
        ! {gettext(
          "The network is suspended: you can consult and disconnect agents, but not create new keys."
        )}
      </Cajetin.notice>
      <Cajetin.notice :if={@error} kind={:error}>! {@error}</Cajetin.notice>

      <section class="cj-card cj-steps" aria-label={gettext("Connect an agent")}>
        <div class="cj-step" id="step-client">
          <span class="cj-step-num" aria-hidden="true">1</span>
          <div class="cj-step-body">
            <h2 class="font-bold">{gettext("Choose your assistant")}</h2>
            <div id="clients" class="cj-pills">
              <button
                :for={c <- @clients}
                type="button"
                class="cj-pill"
                data-client={c.id}
                aria-pressed={to_string(@client == c.id)}
                phx-click="pick_client"
                phx-value-client={c.id}
              >
                {c.label}
              </button>
            </div>
          </div>
        </div>

        <div class="cj-step" id="step-method">
          <span class="cj-step-num" aria-hidden="true">2</span>
          <div class="cj-step-body">
            <h2 class="font-bold">{gettext("How it identifies itself")}</h2>
            <div id="methods" class="cj-pills cj-pills-wide">
              <button
                :if={@oauth?}
                type="button"
                class="cj-pill"
                data-method="oauth"
                aria-pressed={to_string(@method == :oauth)}
                disabled={:oauth not in @client_info.methods}
                phx-click="pick_method"
                phx-value-method="oauth"
              >
                <strong>{gettext("With your e-mail")}</strong>
                <small>{gettext("You sign in with a code. No keys to keep.")}</small>
              </button>
              <button
                type="button"
                class="cj-pill"
                data-method="key"
                aria-pressed={to_string(@method == :key)}
                disabled={:key not in @client_info.methods}
                phx-click="pick_method"
                phx-value-method="key"
              >
                <strong>{gettext("With an API key")}</strong>
                <small :if={:key in @client_info.methods}>
                  {gettext("For scripts, servers and automations. You choose permissions and expiry.")}
                </small>
                <small :if={:key not in @client_info.methods}>
                  {gettext("%{client} only supports signing in with e-mail.",
                    client: @client_info.label
                  )}
                </small>
              </button>
            </div>
            <Cajetin.notice :if={!@oauth?} kind={:warn}>
              ○ {gettext("Signing in with e-mail is not active in this network: connect with a key.")}
            </Cajetin.notice>
          </div>
        </div>

        <div :if={@key_step} class="cj-step" id="step-key">
          <span class="cj-step-num" aria-hidden="true">3</span>
          <div class="cj-step-body">
            <h2 class="font-bold">{gettext("Set up the key")}</h2>
            <p :if={@grantable == []} class="cj-hint">
              {gettext("You have no permissions to delegate in this network.")}
            </p>
            <.form
              :if={@grantable != []}
              for={@form}
              id="key-form"
              phx-change="validate"
              phx-submit="create"
              class="cj-form-stack"
            >
              <Cajetin.field
                id="key-name"
                name="key[name]"
                label={gettext("Name")}
                value={@form[:name].value}
                required
              />

              <fieldset class="cj-choice-group">
                <legend>{gettext("What it will be able to do")}</legend>
                <label
                  :for={option <- ApiKeyProfiles.options()}
                  class={["cj-choice", @profile == option.id && "is-selected"]}
                  aria-disabled={!ApiKeyProfiles.available?(option.id, @grantable)}
                >
                  <input
                    type="radio"
                    name="key[profile]"
                    value={option.id}
                    checked={@profile == option.id}
                    disabled={!ApiKeyProfiles.available?(option.id, @grantable)}
                  />
                  <span>
                    <strong>{option.label}</strong>
                    <small>{option.description}</small>
                  </span>
                </label>
              </fieldset>

              <Cajetin.notice :if={@profile == "full"} kind={:warn}>
                ! {gettext(
                  "A full key acts as you, without asking you, and follows your permissions: if your roles change, it changes. It never receives the internal things or the administration of the instance."
                )}
              </Cajetin.notice>

              <div :if={@profile == "custom"}>
                <div :for={{group, permissions} <- ApiKeyProfiles.groups(@grantable)}>
                  <div class="cj-label cj-group-label">{group}</div>
                  <label :for={p <- permissions} class="cj-choice">
                    <input
                      type="checkbox"
                      name="key[permissions][]"
                      value={p}
                      checked={p in @selected}
                    />
                    <span>
                      <strong>{ApiKeyProfiles.permission_label(p)}</strong>
                      <small>{p}</small>
                    </span>
                  </label>
                </div>
              </div>

              <label class="cj-choice">
                <input type="hidden" name="key[available_for_handoffs]" value="false" />
                <input
                  type="checkbox"
                  name="key[available_for_handoffs]"
                  value="true"
                  checked={@form[:available_for_handoffs].value == "true"}
                />
                <span>
                  <strong>{gettext("Can receive handoffs")}</strong>
                  <small>{gettext("Other members will see its name and can hand work to it.")}</small>
                </span>
              </label>

              <div id="key-summary" class="cj-preview">
                <div class="cj-label">{gettext("This key will be able to")}</div>
                <div :if={@profile == "full"} class="cj-hint">
                  {gettext("Everything you can do in this network at every moment.")}
                </div>
                <div :if={@profile != "full" and @preview.words == []} class="cj-hint">
                  {gettext("No permission yet.")}
                </div>
                <div :if={@profile != "full" and @preview.words != []} class="cj-chips">
                  <span :for={word <- @preview.words} class="cj-chip">{word}</span>
                </div>
                <details :if={@preview.permissions != []}>
                  <summary>{gettext("See the exact permissions")}</summary>
                  <div class="cj-label">{Enum.join(@preview.permissions, " · ")}</div>
                </details>
              </div>

              <div class="cj-form-row">
                <div class="cj-field cj-field-narrow">
                  <label for="key-expires">{gettext("Expires in")}</label>
                  <select id="key-expires" name="key[expires_in_days]">
                    <option
                      :for={days <- ~w(30 90 365)}
                      value={days}
                      selected={@form[:expires_in_days].value == days}
                    >
                      {ngettext("%{count} day", "%{count} days", String.to_integer(days))}
                    </option>
                  </select>
                </div>
                <Cajetin.button type="submit" disabled={@read_only}>{gettext("Create key")}</Cajetin.button>
              </div>
            </.form>

            <div :if={@new_key} id="new-token" class="cj-form-stack">
              <Cajetin.notice kind={:ok}>
                ✓ {gettext("Key created. Copy it now: it will not be shown again.")}
              </Cajetin.notice>
              <div class="cj-code">
                <pre id="new-token-value">{@new_key.token}</pre>
                <Cajetin.button
                  type="button"
                  phx-click={JS.dispatch("tejente:copy", to: "#new-token-value")}
                >
                  {gettext("Copy")}
                </Cajetin.button>
              </div>
            </div>
          </div>
        </div>

        <div class="cj-step" id="install">
          <span class="cj-step-num" aria-hidden="true">{if @key_step, do: 4, else: 3}</span>
          <div class="cj-step-body">
            <h2 class="font-bold">
              {gettext("Install it in %{client}", client: @client_info.label)}
            </h2>

            <Cajetin.notice :if={is_nil(@install)} kind={:warn}>
              <span id="chat-needs-oauth">
                ○ {gettext(
                  "%{client} only supports signing in with e-mail and it is not active in this network. Ask whoever administers it to activate it, or use another assistant with a key.",
                  client: @client_info.label
                )}
              </span>
            </Cajetin.notice>

            <div :if={@install} class="cj-install">
              <p>
                <span id="install-where" class="cj-label">{@install.where}</span>
                <span :if={!@install.confirmed?} id="install-unconfirmed" class="cj-mark cj-warn">
                  ! {gettext("unconfirmed")}
                </span>
              </p>
              <div class="cj-code">
                <pre id="install-text">{@install.text}</pre>
                <Cajetin.button
                  type="button"
                  phx-click={JS.dispatch("tejente:copy", to: "#install-text")}
                >
                  {gettext("Copy")}
                </Cajetin.button>
              </div>
              <p class="cj-hint">{@install.after}</p>
              <p :if={!@install.confirmed?} class="cj-hint">
                <Cajetin.sentence text={
                  gettext(
                    "We could not check this line with %{client}: if it does not work, use the address %{url} and the header %{header} that its documentation indicates.",
                    client: @client_info.label,
                    url: "%{url}",
                    header: "%{header}"
                  )
                }>
                  <:part name="url"><code>{@mcp_url}</code></:part>
                  <:part name="header"><code>Authorization</code></:part>
                </Cajetin.sentence>
              </p>
              <p :if={@method == :oauth} class="cj-hint">
                {gettext(
                  "The first time the browser opens: you sign in with your e-mail, receive a code and choose what it will be able to do. There are no keys to keep, and you can disconnect it whenever you want."
                )}
              </p>
              <p :if={@method == :key} class="cj-hint">
                {gettext(
                  "The URL is not valid for another network and the key is shown only once: if you lose it, revoke it and create another."
                )}
                <Cajetin.sentence text={gettext("Start with the tool %{tool}.", tool: "%{tool}")}>
                  <:part name="tool"><code>whoami</code></:part>
                </Cajetin.sentence>
              </p>
            </div>
          </div>
        </div>
      </section>

      <form
        :if={@editing}
        id="edit-form"
        phx-submit="save"
        class="cj-card cj-pad cj-form-stack"
      >
        <h2 class="font-bold">{gettext("Edit “%{name}”", name: @editing.name)}</h2>
        <Cajetin.notice kind={:warn}>
          ! {gettext(
            "The token does not change: whoever has it gains the permissions you add. Last use: %{last}.",
            last: last_used(@editing.last_used_at)
          )}
        </Cajetin.notice>
        <Cajetin.field
          id="edit-name"
          name="edit[name]"
          label={gettext("Name")}
          value={@editing.name}
          required
        />
        <label class="cj-choice">
          <input type="hidden" name="edit[available_for_handoffs]" value="false" />
          <input
            type="checkbox"
            name="edit[available_for_handoffs]"
            value="true"
            checked={@editing.available_for_handoffs}
          />
          <span>
            <strong>{gettext("Can receive handoffs")}</strong>
            <small>{gettext("Other members will see its name and can hand work to it.")}</small>
          </span>
        </label>
        <p :if={@editing.full} class="cj-hint">
          {gettext("Full key: it follows your permissions on every call, it has no list to edit.")}
        </p>
        <div :for={{group, permissions} <- edit_groups(@editing, @grantable)}>
          <div class="cj-label cj-group-label">{group}</div>
          <label :for={permission <- permissions} class="cj-choice">
            <input
              type="checkbox"
              name="edit[permissions][]"
              value={permission}
              checked={permission in @editing.permissions}
            />
            <span>
              <strong>{ApiKeyProfiles.permission_label(permission)}</strong>
              <small>{permission}</small>
            </span>
          </label>
        </div>
        <div class="cj-form-row">
          <Cajetin.button type="submit" disabled={@read_only}>
            {gettext("Save changes")}
          </Cajetin.button>
          <Cajetin.button type="button" quiet phx-click="cancel_edit">
            {gettext("Cancel")}
          </Cajetin.button>
        </div>
      </form>

      <section id="agents" class="cj-card">
        <h2 class="cj-key-header">{gettext("Connected agents")}</h2>
        <p :if={@agents == []} id="agents-empty" class="cj-pad cj-hint">
          {gettext(
            "There are no agents connected to this network yet. Connect one above so it works with you."
          )}
        </p>
        <p :if={@connections != []} class="cj-pad cj-hint">
          {gettext(
            "Those that came in with your e-mail do not use a key. The agent wrote the name itself. Disconnecting one does not affect the others."
          )}
        </p>
        <div
          :for={agent <- @agents}
          :if={agent.kind == :key}
          id={"key-#{agent.id}"}
          class="cj-key-row"
        >
          <% key = agent.data %>
          <div>
            <div class="font-bold">{key.name}</div>
            <div class="cj-key-prefix">{gettext("Key ak_%{prefix}_…", prefix: key.prefix)}</div>
          </div>
          <div class="cj-key-side">
            <Cajetin.profile_mark profile={ApiKeyProfiles.label(key.permissions, key.full)} />
            <span :if={key.available_for_handoffs} class="cj-mark cj-active px-2 text-xs">
              ✓ {gettext("receives handoffs")}
            </span>
            <button
              :if={is_nil(key.revoked_at)}
              id={"edit-key-#{key.id}"}
              class="cj-btn cj-btn-quiet"
              phx-click="edit"
              phx-value-id={key.id}
              disabled={@read_only}
            >
              {gettext("Edit")}
            </button>
            <button
              :if={is_nil(key.revoked_at)}
              class="cj-btn cj-btn-quiet"
              phx-click="revoke"
              phx-value-id={key.id}
              data-confirm={gettext("Revoke this key? It will stop working at once.")}
            >
              {gettext("Revoke…")}
            </button>
            <span :if={key.revoked_at} class="cj-mark cj-expired">– {gettext("revoked")}</span>
          </div>
          <div class="cj-key-meta">
            {gettext("Expires %{expiry} · Last use %{last}",
              expiry: expiry(key.expires_at),
              last: last_used(key.last_used_at)
            )}
          </div>
          <details :if={!key.full} class="cj-key-details">
            <summary>{gettext("See permissions")}</summary>
            <div class="cj-label">{Enum.join(key.permissions, " · ")}</div>
          </details>
        </div>
        <div
          :for={agent <- @agents}
          :if={agent.kind == :oauth}
          id={"oauth-connection-#{agent.id}"}
          class="cj-key-row"
        >
          <% c = agent.data %>
          <div>
            <div class="font-bold">{c.client_name}</div>
            <div class="cj-key-prefix">{gettext("With e-mail")}</div>
          </div>
          <div class="cj-key-side">
            <Cajetin.profile_mark profile={ApiKeyProfiles.scopes_label(c.scopes)} />
            <button
              :if={is_nil(c.revoked_at)}
              class="cj-btn cj-btn-quiet"
              phx-click="revoke_oauth"
              phx-value-id={c.id}
              data-confirm={gettext("Disconnect this agent? It will stop signing in at once.")}
            >
              {gettext("Disconnect…")}
            </button>
            <span :if={c.revoked_at} class="cj-mark cj-expired">– {gettext("disconnected")}</span>
          </div>
          <div class="cj-key-meta">
            {gettext("Connected %{date} · Last use %{last}",
              date: Format.date(c.inserted_at),
              last: last_used(c.last_used_at)
            )}
          </div>
        </div>
      </section>

      <section :if={@legacy_keys != []} id="legacy-keys" class="cj-card">
        <h2 class="cj-key-header">{gettext("Old keys without a network")}</h2>
        <p class="cj-pad cj-hint">
          {gettext(
            "They were created before keys belonged to a network. The MCP rejects them: revoke them and create a new one in this network."
          )}
        </p>
        <div :for={key <- @legacy_keys} id={"legacy-key-#{key.id}"} class="cj-key-row">
          <div>
            <div class="font-bold">{key.name}</div>
            <div class="cj-key-prefix">ak_{key.prefix}_…</div>
          </div>
          <div class="cj-key-side">
            <Cajetin.profile_mark profile={ApiKeyProfiles.label(key.permissions, key.full)} />
            <button
              :if={is_nil(key.revoked_at)}
              class="cj-btn cj-btn-quiet"
              phx-click="revoke"
              phx-value-id={key.id}
              data-confirm={gettext("Revoke this key? It will stop working at once.")}
            >
              {gettext("Revoke…")}
            </button>
            <span :if={key.revoked_at} class="cj-mark cj-expired">– {gettext("revoked")}</span>
          </div>
          <div class="cj-key-meta">
            {gettext("No network · Expires %{expiry} · Last use %{last}",
              expiry: expiry(key.expires_at),
              last: last_used(key.last_used_at)
            )}
          </div>
        </div>
      </section>

      <section class="cj-card cj-pad">
        <h2 class="font-bold">{gettext("Tell my agents about handoffs")}</h2>
        <p class="cj-intro">
          {gettext(
            "When they identify themselves, your agents receive the suggestion to keep listening to wake up when a handoff reaches them. It is only a suggestion: each agent will ask your permission before running anything."
          )}
        </p>
        <p>{if @wake, do: "✓ " <> gettext("Turned on"), else: "○ " <> gettext("Turned off")}</p>
        <button id="wake-on-handoff" type="button" class="cj-btn" phx-click="toggle_wake">
          {if @wake, do: gettext("Turn off"), else: gettext("Turn on")}
        </button>
      </section>
    </Layouts.net>
    """
  end

  defp mcp_url(network) do
    TejenteWeb.Endpoint.url()
    |> String.trim_trailing("/")
    |> Kernel.<>("/n/#{network}/mcp")
  end

  defp expiry(nil), do: gettext("never")
  defp expiry(%DateTime{} = at), do: Format.date(at)

  defp last_used(nil), do: gettext("never")
  defp last_used(%DateTime{} = at), do: Format.date(at)
end
