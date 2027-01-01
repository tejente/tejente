defmodule TejenteWeb.AdminNetworksLive do
  @moduledoc """
  Administration of networks (WB15, mock-up `docs/design/AdminRedes.html`): the instance admin lists,
  creates, suspends, resumes, exports and deletes networks. Of their people it only names the first
  administrator of each one (AUTH22): by invitation, whether or not the e-mail has an account, which it may
  withdraw while the network has no administrator. It lives outside `/n/:network` and has no way to a
  network's claims: the admin has no membership (ADR-032). Every action is a use case of `networks` that
  authorizes the actor itself. It may also demand that a network pays its AI with its own OpenRouter key (AIK6),
  and sees whether it has one and whether it fails, never which; of one with an AI credit, how much, what it spent and where it stands
  (OR21). Of a network born from open registration it sees the day it is deleted,
  if it has one, and may change it or take it away (OR12, OR14).
  """
  use TejenteWeb, :live_view

  alias Tejente.Networks.Memberships.Application.{FirstAdminStatus, WithdrawFirstInvitation}
  alias Tejente.Networks.Settings.Application.RequireNetworkAiKey
  alias TejenteWeb.{AiCredit, Cajetin, Format, NetworkForm, PubSubRelay}
  alias TejenteWeb.Setup.Administrator

  alias Tejente.Networks.Networks.Application.{
    CreateNetwork,
    DeleteNetwork,
    ListNetworks,
    ResumeNetwork,
    SetExpiry,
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
         dating: nil,
         naming: nil,
         naming_values: %{},
         naming_errors: %{},
         invited: nil
       )
       |> load()}

  defp load(socket) do
    {:ok, networks} = ListNetworks.run(%{actor: socket.assigns.current_actor})

    assign(socket,
      networks: networks,
      first_admins: first_admins(socket, networks),
      credits: credits(networks)
    )
  end

  # one read of what was spent for all of them, and none with no credit
  defp credits(networks) do
    AiCredit.all(
      for %{id: id, status: status, ai_key: %{credit: %{} = terms, set: set}} <- networks,
          status != :deleted,
          into: %{},
          do: {id, {terms, set}}
    )
  end

  # nothing about people for who may not name administrators
  defp first_admins(socket, networks) do
    for %{id: id, status: status} <- networks,
        status != :deleted,
        {:ok, state} <- [FirstAdminStatus.run(%{actor: actor(socket), network: id})],
        into: %{},
        do: {id, state}
  end

  @impl true
  def handle_event("create", %{"create" => %{"id" => id, "name" => name}}, socket) do
    input = %{actor: actor(socket), id: id, name: name, first_area: NetworkForm.first_area()}

    case CreateNetwork.run(input) do
      {:ok, _} ->
        {:noreply, socket |> load() |> assign(info: gettext("Network created."), error: nil)}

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

  def handle_event("require_key", %{"id" => id}, socket),
    do:
      require_key(socket, id, true, gettext("The network must now have its own OpenRouter key."))

  def handle_event("free_key", %{"id" => id}, socket),
    do:
      require_key(
        socket,
        id,
        false,
        gettext("The network may use the OpenRouter key of the instance again.")
      )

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

  def handle_event("ask_date", %{"id" => id}, socket),
    do: {:noreply, assign(socket, dating: id, error: nil, info: nil)}

  def handle_event("cancel_date", _params, socket),
    do: {:noreply, assign(socket, :dating, nil)}

  def handle_event("no_date", %{"id" => id}, socket),
    do: {:noreply, set_expiry(socket, id, nil, gettext("The network no longer has an end."))}

  def handle_event(
        "set_date",
        %{"expiry" => %{"date" => date}},
        %{assigns: %{dating: id}} = socket
      )
      when is_binary(id) do
    case Date.from_iso8601(date) do
      {:ok, day} ->
        at = DateTime.new!(day, ~T[00:00:00], "Etc/UTC")
        {:noreply, set_expiry(socket, id, at, gettext("Date saved."))}

      _ ->
        {:noreply, assign(socket, error: bad_date(), info: nil)}
    end
  end

  def handle_event("ask_admin", %{"id" => id}, socket),
    do:
      {:noreply,
       assign(socket,
         naming: id,
         naming_values: %{},
         naming_errors: %{},
         invited: nil,
         error: nil,
         info: nil
       )}

  def handle_event("cancel_admin", _params, socket),
    do: {:noreply, assign(socket, :naming, nil)}

  def handle_event("name_admin", %{"admin" => params}, %{assigns: %{naming: id}} = socket)
      when is_binary(id) do
    network = %{id: id, name: network_name(socket, id)}

    case Administrator.name_first_admin(actor(socket), network, params) do
      {:ok, sent} ->
        {:noreply, socket |> load() |> assign(naming: nil, invited: sent, info: nil, error: nil)}

      {:error, :not_needed} ->
        {:noreply,
         socket
         |> load()
         |> assign(
           naming: nil,
           error: gettext("The network already has an administrator or an invitation."),
           info: nil
         )}

      {:error, errors} ->
        {:noreply, assign(socket, naming_values: params, naming_errors: errors)}
    end
  end

  def handle_event("withdraw", %{"network" => network, "id" => id}, socket) do
    input = %{actor: actor(socket), network: network, id: id}

    case WithdrawFirstInvitation.run(input) do
      :ok ->
        {:noreply,
         socket
         |> load()
         |> assign(info: gettext("Invitation withdrawn."), error: nil, invited: nil)}

      {:error, _} ->
        {:noreply,
         socket
         |> load()
         |> assign(
           error: gettext("That invitation can no longer be withdrawn."),
           info: nil,
           invited: nil
         )}
    end
  end

  defp network_name(socket, id),
    do: Enum.find_value(socket.assigns.networks, id, &(&1.id == id && &1.name))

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

  defp set_expiry(socket, id, at, done) do
    case SetExpiry.run(%{actor: actor(socket), id: id, expires_at: at}) do
      {:ok, _} ->
        PubSubRelay.network_changed(id)
        socket |> load() |> assign(dating: nil, info: done, error: nil)

      {:error, {:invalid, _, :expires_at}} ->
        assign(socket, error: bad_date(), info: nil)

      {:error, error} ->
        assign(socket,
          error: gettext("It could not be done: %{reason}", reason: describe(error)),
          info: nil
        )
    end
  end

  defp bad_date, do: gettext("The date must be after today and within ten years.")

  defp require_key(socket, id, required, done) do
    case RequireNetworkAiKey.run(%{actor: actor(socket), id: id, required: required}) do
      :ok ->
        # its administrators see the notice at once in the screens they have open
        PubSubRelay.network_changed(id)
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

  defp describe({:already_exists, _, id}), do: gettext("“%{id}” already exists.", id: id)

  defp describe({:invalid, _, field}),
    do:
      gettext("the field %{field} is not valid (use lowercase letters, numbers and hyphens).",
        field: field
      )

  defp describe({:not_found, _, id}), do: gettext("“%{id}” was not found.", id: id)
  defp describe({:network_deleted, id}), do: gettext("“%{id}” has been deleted.", id: id)
  defp describe({:forbidden, _}), do: gettext("you are not allowed.")

  defp describe({:open_network, id}),
    do:
      gettext("“%{id}” was created by registration: whether it needs its own key is fixed.",
        id: id
      )

  defp describe(_), do: gettext("check the data and try again.")

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.instance flash={@flash} active={:networks} width={:wide} {header_assigns(assigns)}>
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
      <div
        :if={Tejente.Shared.Authorization.allowed?(@current_actor, "networks.network.import")}
        class="cj-actions"
      >
        <Cajetin.button id="import-network" navigate={~p"/admin/networks/import"}>
          {gettext("Import network")}
        </Cajetin.button>
      </div>
      <Cajetin.notice :if={@info} kind={:ok}>✓ {@info}</Cajetin.notice>
      <Cajetin.notice :if={@error} kind={:error}>! {@error}</Cajetin.notice>
      <section :if={@invited} id="invited" class="cj-card cj-pad cj-stack">
        <%= case @invited.mail do %>
          <% :sent -> %>
            <Cajetin.notice kind={:ok}>
              ✓ {gettext("We have e-mailed the invitation to %{email}.", email: @invited.email)}
            </Cajetin.notice>
          <% :failed -> %>
            <Cajetin.notice kind={:error}>
              ! {gettext(
                "The e-mail to %{email} could not be sent. Withdraw the invitation and make another.",
                email: @invited.email
              )}
            </Cajetin.notice>
          <% :unavailable -> %>
            <Cajetin.notice>
              ! {gettext("Mail is not configured: pass the link to %{email} yourself.",
                email: @invited.email
              )}
            </Cajetin.notice>
            <div class="cj-field">
              <label for="invited_link">{gettext("Invitation link (shown once)")}</label>
              <input id="invited_link" readonly value={@invited.link} />
            </div>
        <% end %>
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
                <span :if={n.origin == :open} id={"origin-#{n.id}"} class="cj-label">
                  · {gettext("created by registration")}
                </span>
              </td>
              <td>
                <Cajetin.state_mark state={status(n.status)} />
                {ngettext("%{count} member", "%{count} members", n.members)}
                <div :if={@first_admins[n.id]} id={"admin-state-#{n.id}"}>
                  <.first_admin network={n.id} state={@first_admins[n.id]} />
                </div>
                <div :if={n.status != :deleted} id={"ai-key-#{n.id}"}>
                  <.ai_key state={n.ai_key} credit={@credits[n.id]} />
                </div>
                <div :if={@credits[n.id]} id={"credit-#{n.id}"}>
                  <.credit credit={@credits[n.id]} key_fails={n.ai_key.failing} />
                </div>
                <div :if={n.expiry} id={"expiry-#{n.id}"}>
                  <.expiry expiry={n.expiry} />
                </div>
              </td>
              <td>
                <span
                  :if={n.status != :deleted}
                  style="display: flex; flex-wrap: wrap; gap: 12px; padding: 8px"
                >
                  <a href={"/admin/networks/#{n.id}/export"} download>
                    {gettext("Download configuration (network.json)")}
                  </a>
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
                    :if={n.origin != :open and !n.ai_key.required}
                    id={"require-key-#{n.id}"}
                    class="cj-btn cj-btn-quiet"
                    phx-click="require_key"
                    phx-value-id={n.id}
                    data-confirm={
                      if(!n.ai_key.set,
                        do:
                          gettext(
                            "The AI of “%{network}” stops working until its administrators add their own OpenRouter key. Continue?",
                            network: n.name
                          )
                      )
                    }
                  >
                    {gettext("Require its own AI key")}
                  </button>
                  <button
                    :if={n.origin != :open and n.ai_key.required}
                    id={"free-key-#{n.id}"}
                    class="cj-btn cj-btn-quiet"
                    phx-click="free_key"
                    phx-value-id={n.id}
                    data-confirm={
                      if(!n.ai_key.set,
                        do:
                          gettext("The instance will pay the AI of “%{network}”. Continue?",
                            network: n.name
                          )
                      )
                    }
                  >
                    {gettext("Stop requiring its own AI key")}
                  </button>
                  <button
                    :if={n.origin == :open}
                    id={"date-#{n.id}"}
                    class="cj-btn cj-btn-quiet"
                    phx-click="ask_date"
                    phx-value-id={n.id}
                  >
                    {if n.expiry, do: gettext("Change its end…"), else: gettext("Give it an end…")}
                  </button>
                  <button
                    :if={n.expiry}
                    id={"no-date-#{n.id}"}
                    class="cj-btn cj-btn-quiet"
                    phx-click="no_date"
                    phx-value-id={n.id}
                  >
                    {gettext("Remove its end")}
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
        :if={@dating}
        for={%{}}
        as={:expiry}
        id="date-form"
        phx-submit="set_date"
        class="cj-card cj-pad cj-stack"
      >
        <h2 class="font-bold">
          {gettext("End of %{network}", network: network_label(@networks, @dating))}
        </h2>
        <p class="cj-small">
          {gettext(
            "That day it is deleted, with the account that created it if it is in no other network. It cannot be undone. Its administrators are told 7 days and 1 day before."
          )}
        </p>
        <Cajetin.field
          id="expiry_date"
          name="expiry[date]"
          type="date"
          label={gettext("Day it is deleted")}
          required
        />
        <div class="cj-row">
          <Cajetin.button type="submit">{gettext("Save the date")}</Cajetin.button>
          <Cajetin.button type="button" quiet phx-click="cancel_date">
            {gettext("Cancel")}
          </Cajetin.button>
        </div>
      </.form>

      <.form
        :if={@naming}
        for={%{}}
        as={:admin}
        id="name-admin-form"
        phx-submit="name_admin"
        class="cj-card cj-pad cj-stack"
      >
        <h2 class="font-bold">
          {gettext("Name the administrator of %{network}", network: network_label(@networks, @naming))}
        </h2>
        <p class="cj-small">
          {gettext(
            "They get an invitation, also when the e-mail already has an account: nobody is added without accepting."
          )}
        </p>
        <Cajetin.field
          id="admin_name"
          name="admin[name]"
          label={gettext("Name")}
          value={@naming_values["name"]}
          error={@naming_errors[:name]}
          autocomplete="off"
          required
        />
        <Cajetin.field
          id="admin_email"
          name="admin[email]"
          type="email"
          label={gettext("E-mail")}
          value={@naming_values["email"]}
          error={@naming_errors[:email]}
          autocomplete="off"
          required
        />
        <div class="cj-row">
          <Cajetin.button type="submit">{gettext("Invite")}</Cajetin.button>
          <Cajetin.button type="button" quiet phx-click="cancel_admin">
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
        <Cajetin.button type="submit">{gettext("Create network")}</Cajetin.button>
      </.form>
    </Layouts.instance>
    """
  end

  attr :expiry, :map, required: true

  defp expiry(%{expiry: %{waiting?: true}} = assigns) do
    ~H"""
    <span class="cj-mark cj-warn px-2 py-0.5 text-xs">
      ! {gettext("Its administrators could not be told: it is not deleted until they are")}
    </span>
    """
  end

  defp expiry(assigns) do
    ~H"""
    <span>{gettext("It is deleted on %{day}", day: Format.date(@expiry.ends_at))}</span>
    """
  end

  attr :state, :map, required: true
  attr :credit, :map, default: nil

  # with no key of its own, the credit pays while it is in use; its line under this one says the rest
  defp ai_key(%{state: %{set: false, credit: %{}}} = assigns) do
    ~H"""
    <span :if={@credit && @credit.state == :in_use}>
      {gettext("AI paid with a credit of the instance")}
    </span>
    """
  end

  defp ai_key(%{state: %{required: true, set: false}} = assigns) do
    ~H"""
    <span class="cj-mark cj-warn px-2 py-0.5 text-xs">
      ! {gettext("Setup pending: its own OpenRouter key is missing")}
    </span>
    """
  end

  defp ai_key(%{state: %{set: true, failing: true}} = assigns) do
    ~H"""
    <span class="cj-mark cj-warn px-2 py-0.5 text-xs">
      ! {gettext("Its own OpenRouter key does not work: its AI is stopped")}
    </span>
    """
  end

  defp ai_key(%{state: %{set: true}} = assigns) do
    ~H"""
    <span>
      {if @state.required,
        do: gettext("AI paid with its own key (required)"),
        else: gettext("AI paid with its own key")}
    </span>
    """
  end

  defp ai_key(assigns) do
    ~H"""
    <span>{gettext("AI paid by the instance")}</span>
    """
  end

  attr :credit, :map, required: true
  attr :key_fails, :boolean, required: true

  defp credit(assigns) do
    ~H"""
    <span>
      {gettext("AI credit of the instance: %{credit} · spent %{spent} · left %{left}",
        credit: AiCredit.amount(@credit.credit_usd),
        spent: AiCredit.amount(@credit.spent),
        left: AiCredit.amount(@credit.left)
      )}
    </span>
    <%!-- the line of the key, above, already says that it fails and that nothing is paid --%>
    <span :if={@credit.state == :own_key and @key_fails} class="cj-mark px-2 py-0.5 text-xs">
      {gettext("Not used")}
    </span>
    <span
      :if={@credit.state != :own_key or !@key_fails}
      class={[
        "cj-mark px-2 py-0.5 text-xs",
        if(@credit.state in [:in_use, :own_key], do: "cj-ok", else: "cj-warn")
      ]}
    >
      {if @credit.state in [:in_use, :own_key], do: "✓", else: "!"} {credit_state(@credit.state)}
    </span>
    """
  end

  defp credit_state(:in_use), do: gettext("In use")
  defp credit_state(:own_key), do: gettext("Not used: it pays with its own key")
  defp credit_state(:spent), do: gettext("Spent")
  defp credit_state(:capped), do: gettext("Stopped by the monthly limit")
  defp credit_state(:unknown), do: gettext("It cannot be checked now")

  attr :network, :string, required: true
  attr :state, :any, required: true

  defp first_admin(%{state: :none} = assigns) do
    ~H"""
    <span>{gettext("No administrator")}</span>
    <button
      id={"name-admin-#{@network}"}
      class="cj-btn cj-btn-quiet"
      phx-click="ask_admin"
      phx-value-id={@network}
    >
      {gettext("Name its administrator")}
    </button>
    """
  end

  defp first_admin(%{state: :has_admin} = assigns) do
    ~H"""
    <span>{gettext("Has an administrator")}</span>
    """
  end

  defp first_admin(%{state: {:invited, invitation}} = assigns) do
    assigns = assign(assigns, :invitation, invitation)

    ~H"""
    <span>{gettext("Administrator invited: %{email}", email: @invitation.email)}</span>
    <button
      :if={@invitation.withdrawable}
      id={"withdraw-#{@network}"}
      class="cj-btn cj-btn-quiet"
      phx-click="withdraw"
      phx-value-network={@network}
      phx-value-id={@invitation.id}
    >
      {gettext("Withdraw the invitation")}
    </button>
    """
  end

  defp network_label(networks, id),
    do: Enum.find_value(networks, id, &(&1.id == id && &1.name))

  defp status(:active), do: :active
  defp status(:suspended), do: :suspended
  defp status(_), do: :deleted
end
