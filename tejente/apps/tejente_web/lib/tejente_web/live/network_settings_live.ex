defmodule TejenteWeb.NetworkSettingsLive do
  @moduledoc """
  “Network settings” for its admin (NS1, NS2, NS6; mock-up `EditarRed`): name, description, state and counts,
  the fixed id, and what the whole network decides: the defaults the form of a new area is preloaded with,
  the escalation of disputes and the notice before a claim expires. An area's own value always wins, and
  what is not set keeps the fixed behaviour (shown as “Not set”). Each use case checks the admin flag.
  """
  use TejenteWeb, :live_view

  alias Tejente.Knowledge.Documents.Application.GetStorage
  alias Tejente.Networks.Settings.Application.{GetNetworkSettings, UpdateNetworkProfile}
  alias TejenteWeb.{Cajetin, NetworkOptions}

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket |> assign(page_title: gettext("Network settings"), info: nil, error: nil) |> load()}
  end

  defp load(socket) do
    {:ok, settings} = GetNetworkSettings.run(base(socket))
    {:ok, storage} = GetStorage.run(socket.assigns.deps)
    assign(socket, settings: settings, network_name: settings.name, storage: storage)
  end

  defp base(socket), do: %{actor: socket.assigns.current_actor, network: socket.assigns.network}

  @impl true
  def handle_info({:domain_event, _}, socket), do: {:noreply, load(socket)}
  def handle_info({:network_changed, _}, socket), do: {:noreply, load(socket)}
  def handle_info(_message, socket), do: {:noreply, socket}

  @impl true
  def handle_event("save", %{"network" => f}, socket) do
    input = base(socket) |> Map.put(:name, f["name"]) |> Map.merge(changes(f))

    case UpdateNetworkProfile.run(input) do
      {:ok, _} -> {:noreply, socket |> load() |> assign(info: gettext("Saved."), error: nil)}
      {:error, error} -> {:noreply, assign(socket, error: describe(error), info: nil)}
    end
  end

  # An empty choice clears the value: the network goes back to the fixed behaviour.
  defp changes(f) do
    %{
      description: f["description"],
      default_ttl: blank_to_nil(f["default_ttl"]),
      default_level: blank_to_nil(f["default_level"]),
      escalation_deadline: blank_to_nil(f["escalation_deadline"]),
      expiry_warning: blank_to_nil(f["expiry_warning"])
    }
  end

  # one decimal, rounded up: a small file is not zero
  defp megabytes(bytes), do: Cajetin.number(ceil(bytes / 100_000) / 10)

  defp blank_to_nil(value), do: if(value in [nil, ""], do: nil, else: value)

  defp describe({:invalid, _, :name}), do: gettext("The name cannot be empty.")

  defp describe({:invalid, _, :description}),
    do: gettext("The description allows at most 1000 characters.")

  defp describe({:invalid, _, _field}),
    do: gettext("That value is not among the ones that can be chosen.")

  defp describe({:forbidden, _}), do: gettext("You are not allowed to administer this network.")
  defp describe({:network_deleted, _}), do: gettext("The network no longer exists.")
  defp describe(_other), do: gettext("It could not be saved.")

  attr :id, :string, required: true
  attr :name, :string, required: true
  attr :label, :string, required: true
  attr :value, :string, default: nil
  attr :options, :list, required: true
  attr :unset, :string, required: true
  attr :disabled, :boolean, default: false
  slot :hint

  defp choice(assigns) do
    ~H"""
    <div class="cj-field">
      <label for={@id}>{@label}</label>
      <select id={@id} name={@name} disabled={@disabled}>
        <option value="" selected={@value in [nil, ""]}>{@unset}</option>
        <option :for={{value, label} <- @options} value={value} selected={@value == value}>
          {label}
        </option>
      </select>
      <span :if={@hint != []} class="cj-label">{render_slot(@hint)}</span>
    </div>
    """
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.net flash={@flash} active={:admin} {net_assigns(assigns)}>
      <p class="cj-label">
        <.link id="back" navigate={"/n/#{@network}/admin"}>{gettext("← Administer")}</.link>
      </p>
      <Cajetin.page_header
        title={gettext("Network settings")}
        intro={gettext("What applies to the whole network. Each area can fine-tune it afterwards.")}
      />
      <Cajetin.notice :if={@info} kind={:ok}>✓ {@info}</Cajetin.notice>
      <Cajetin.notice :if={@error} kind={:error}>! {@error}</Cajetin.notice>

      <section class="cj-card">
        <div class="cj-strip">
          <Cajetin.strip_cell label={gettext("Status")}>
            <span id="network-state">
              <Cajetin.state_mark state={
                if @settings.status == :active, do: :active, else: :suspended
              } />
            </span>
          </Cajetin.strip_cell>
          <Cajetin.strip_cell label={gettext("Members")}>
            <span id="network-members">{@settings.members}</span>
          </Cajetin.strip_cell>
          <Cajetin.strip_cell label={gettext("Areas")}>
            <span id="network-areas">{@settings.areas}</span>
          </Cajetin.strip_cell>
          <Cajetin.strip_cell :if={@storage} label={gettext("Files")}>
            <span id="network-storage">
              {gettext("%{used} of %{limit} MB",
                used: megabytes(@storage.used),
                limit: div(@storage.limit, 1_000_000)
              )}
            </span>
          </Cajetin.strip_cell>
        </div>
      </section>

      <.form
        for={%{}}
        as={:network}
        id="network-form"
        phx-submit="save"
        style="display: flex; flex-direction: column; gap: 24px"
      >
        <section class="cj-card cj-pad" style="display: flex; flex-direction: column; gap: 16px">
          <h2 class="font-bold">{gettext("The network")}</h2>
          <Cajetin.field
            id="network_name"
            name="network[name]"
            label={gettext("Name")}
            value={@settings.name}
            maxlength="80"
          />
          <div class="cj-field">
            <label for="network_description">{gettext("Description")}</label>
            <textarea id="network_description" name="network[description]" rows="3" maxlength="1000">{@settings.description}</textarea>
            <span class="cj-label">{gettext("Members see it in “Your networks”.")}</span>
          </div>
          <div class="cj-field">
            <span style="font-weight: 700">{gettext("Identifier")}</span>
            <code id="network-id">{@settings.id}</code>
            <span class="cj-label">
              {gettext("Fixed: it forms the address of the agents, /n/%{id}/mcp.", id: @settings.id)}
            </span>
          </div>
        </section>

        <section class="cj-card cj-pad" style="display: flex; flex-direction: column; gap: 16px">
          <h2 class="font-bold">{gettext("For new areas")}</h2>
          <div style="display: flex; flex-wrap: wrap; gap: 16px">
            <div style="flex: 1 1 200px">
              <.choice
                id="network_ttl"
                name="network[default_ttl]"
                label={gettext("Claims expire after")}
                value={@settings.default_ttl}
                options={NetworkOptions.ttl()}
                unset={gettext("Not set (each area decides)")}
              />
            </div>
            <div style="flex: 1 1 200px">
              <.choice
                id="network_level"
                name="network[default_level]"
                label={gettext("How it is written")}
                value={@settings.default_level}
                options={NetworkOptions.level()}
                unset={gettext("Not set (reviewed before publishing)")}
              />
            </div>
          </div>
          <span class="cj-label">
            {gettext("It is what the form to create an area proposes. Existing areas do not change.")}
          </span>
        </section>

        <section class="cj-card cj-pad" style="display: flex; flex-direction: column; gap: 16px">
          <h2 class="font-bold">{gettext("Decisions")}</h2>
          <.choice
            id="network_escalation"
            name="network[escalation_deadline]"
            label={gettext("A dispute left undecided is escalated after")}
            value={@settings.escalation_deadline}
            options={NetworkOptions.escalation()}
            unset={gettext("14 days (the usual one)")}
          >
            <:hint>{gettext("An area with its own deadline keeps it.")}</:hint>
          </.choice>
          <.choice
            id="network_warning"
            name="network[expiry_warning]"
            label={gettext("Warn before a claim expires")}
            value={@settings.expiry_warning}
            options={NetworkOptions.warning()}
            unset={gettext("14 days before (the usual one)")}
          />
        </section>

        <div style="display: flex; flex-wrap: wrap; gap: 16px; align-items: center">
          <Cajetin.button type="submit" disabled={@read_only}>
            {gettext("Save changes")}
          </Cajetin.button>
          <span :if={@read_only} class="cj-label">
            {gettext("The network is suspended: read only.")}
          </span>
        </div>
      </.form>

      <p class="cj-label">
        {gettext(
          "Whoever administers the instance suspends, exports or deletes the network. That way nobody can delete it from inside by mistake."
        )}
      </p>
    </Layouts.net>
    """
  end
end
