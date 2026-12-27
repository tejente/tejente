defmodule TejenteWeb.WelcomeAgentLive do
  @moduledoc """
  Step 1 of the onboarding of a network (ON28–ON36, ON42): the administrator names their agent, gets its first
  full key ready to paste (or, for Claude and ChatGPT, the address to add) and the page says by itself when it
  has connected, and leads to step 2. Who arrives with no reference and already has an agent here goes there
  at once.

  The secret of the key lives only in this page (`Hidden`), so a reload does not bring it back. What the
  address carries is signed by the server: the id of the key this page created, or the connections the person
  had when they began to wait. So an address cannot be made up to point at another key, and a reload goes on
  waiting for the same thing. While it waits, and only then, it looks every few seconds.
  """
  use TejenteWeb, :live_view

  alias Tejente.Accounts.ApiKeys.Application.{CreateApiKey, ListApiKeys, RevokeApiKey}
  alias Tejente.Accounts.ApiKeys.Domain.ApiKeyName
  alias Tejente.Accounts.OAuth.ListConnections
  alias TejenteWeb.{ApiKeyProfiles, Cajetin, DomainErrorTranslator, Hidden}
  alias TejenteWeb.Connect.{Clients, Components}
  alias TejenteWeb.Mail.AccountMail
  alias TejenteWeb.{NetworkWelcome, Onboarding, Uuid}
  alias TejenteWeb.OAuth.Pilot

  require Logger

  @poll_ms 2_500
  @days 90
  @salt "onboarding agent"
  @default_client "claude_code"
  # these two only sign in with the e-mail (ON34); the others are given a key
  @email_only ~w(claude chatgpt)

  @doc "What the address carries to go on waiting for a key created here."
  def ref(user_id, network, key_id, client),
    do: sign({:key, user_id, network, key_id, client})

  defp wait_ref(user_id, network, known, client),
    do: sign({:oauth, user_id, network, known, client})

  defp sign(data), do: Phoenix.Token.sign(TejenteWeb.Endpoint, @salt, data)

  defp verify(token) when is_binary(token),
    do: Phoenix.Token.verify(TejenteWeb.Endpoint, @salt, token, max_age: @days * 86_400)

  defp verify(_token), do: :error

  @impl true
  def mount(params, _session, socket) do
    cond do
      not NetworkWelcome.pending?(socket.assigns) ->
        {:ok, leave(socket)}

      # ON42: who left to talk to their agent comes back to the invitation
      not referenced?(params) and agent?(socket) ->
        {:ok, invite(socket)}

      true ->
        {:ok,
         assign(socket,
           page_title: gettext("Connect your agent"),
           email_off: email_off(socket),
           address: :unread,
           timer: nil
         )}
    end
  end

  defp referenced?(params), do: Map.has_key?(params, "key") or Map.has_key?(params, "wait")

  # a full key that has been used, or a connection by e-mail, of this person in this network and still alive
  defp agent?(socket) do
    now = DateTime.utc_now()

    Enum.any?(keys(socket), &(&1.full and &1.last_used_at != nil and alive?(&1, now))) or
      Enum.any?(connections(socket), &is_nil(&1.revoked_at))
  end

  defp alive?(key, now),
    do:
      is_nil(key.revoked_at) and
        (key.expires_at == nil or DateTime.compare(now, key.expires_at) == :lt)

  # why the e-mail way is not there, or nil (ON35, ML10): no mail for the network, or none that a PIN of this
  # person, who is in several, could go by
  defp email_off(%{assigns: %{network: network, current_actor: %{id: user_id}}}) do
    cond do
      not AccountMail.reaches?(user_id) -> no_mail(network)
      not Pilot.enabled?(network) -> :oauth
      true -> nil
    end
  end

  defp no_mail(network),
    do: if(AccountMail.network_has_mail?(network), do: :several, else: :mail)

  @impl true
  def handle_params(params, _uri, socket) do
    address =
      case params do
        %{"key" => key} -> {:key, key}
        %{"wait" => wait} -> {:wait, wait}
        _ -> nil
      end

    # the address this page has just written brings nothing new
    if address == socket.assigns.address,
      do: {:noreply, socket},
      else: {:noreply, socket |> assign(address: address) |> read(address)}
  end

  defp read(socket, address) do
    %{current_actor: %{id: user_id}, network: network} = socket.assigns
    socket = reset(socket)

    with {kind, token} <- address,
         {:ok, {signed, ^user_id, ^network, what, client}} <- verify(token),
         true <- Clients.get(client) != nil do
      resume(socket, kind, signed, what, client)
    else
      _ -> socket
    end
  end

  defp reset(socket) do
    socket
    |> assign(
      state: :choose,
      client: @default_client,
      name: default_name(socket.assigns.member_name),
      error: nil,
      paste: nil,
      waiting: nil,
      # the assistant of the wait: the form of another key may select a different one
      waited: nil,
      another?: false,
      agent: nil
    )
    |> schedule()
  end

  defp resume(socket, :key, :key, id, client) do
    case own_key(socket, id) do
      nil -> socket
      key -> socket |> assign(client: client, name: key.name) |> listen({:key, key}) |> look()
    end
  end

  defp resume(%{assigns: %{email_off: nil}} = socket, :wait, :oauth, known, client),
    do: socket |> assign(client: client) |> listen({:oauth, known}) |> look()

  defp resume(socket, _kind, _signed, _what, _client), do: socket

  # a key this page could have created, of this person in this network, and still alive
  defp own_key(socket, id) do
    Enum.find(keys(socket), fn key ->
      key.id == id and key.full and key.expires_at != nil and
        DateTime.diff(key.expires_at, key.inserted_at, :day) == @days and
        alive?(key, DateTime.utc_now())
    end)
  end

  defp keys(%{assigns: %{current_actor: actor, network: network}}) do
    {:ok, keys} = ListApiKeys.run(%{actor: actor, network: network})
    keys
  end

  defp connections(%{assigns: %{current_actor: actor, network: network}}) do
    {:ok, connections} = ListConnections.run(%{user_id: actor.id, network: network})
    connections
  end

  # ── events ───────────────────────────────────────────────────────────────────────────────────

  @impl true
  def handle_event("pick_client", %{"client" => id}, socket) do
    if form?(socket.assigns) and Clients.get(id) != nil and id not in disabled(socket.assigns),
      do: {:noreply, assign(socket, client: id, error: nil)},
      else: {:noreply, socket}
  end

  def handle_event("change", %{"name" => name}, socket) when is_binary(name),
    do: {:noreply, assign(socket, name: String.slice(name, 0, 200), error: nil)}

  # sent twice, the second finds no form
  def handle_event("create", params, socket) do
    # mail or OAuth may have gone since the page opened
    socket = assign(socket, email_off: email_off(socket))

    cond do
      not form?(socket.assigns) -> {:noreply, socket}
      # no longer an administrator, suspended or ended elsewhere: nothing is created
      not NetworkWelcome.pending?(socket.assigns) -> {:noreply, leave(socket)}
      socket.assigns.client in @email_only -> {:noreply, wait_for_email(socket)}
      true -> {:noreply, create_key(socket, params["name"])}
    end
  end

  def handle_event("another", _params, %{assigns: %{waiting: {:key, _}, paste: nil}} = socket),
    do: {:noreply, assign(socket, another?: true, error: nil)}

  # ON28: on to step 2; the onboarding goes on
  def handle_event("continue", _params, %{assigns: %{state: :connected}} = socket),
    do: {:noreply, invite(socket)}

  def handle_event("finish", _params, socket) do
    to = NetworkWelcome.finish(socket.assigns.current_actor, socket.assigns.network)
    {:noreply, push_navigate(socket, to: to)}
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp leave(socket), do: push_navigate(socket, to: ~p"/n/#{socket.assigns.network}")

  defp invite(socket),
    do: push_navigate(socket, to: ~p"/n/#{socket.assigns.network}/welcome/invite")

  defp form?(assigns), do: assigns.state == :choose or assigns.another?

  defp disabled(%{email_off: nil}), do: []
  defp disabled(_assigns), do: @email_only

  defp wait_for_email(%{assigns: %{email_off: nil}} = socket) do
    %{current_actor: actor, network: network, client: client, waiting: previous} = socket.assigns
    known = Enum.map(connections(socket), & &1.id)
    ref = wait_ref(actor.id, network, known, client)

    socket
    |> revoke_unused(previous)
    |> assign(another?: false, error: nil, paste: paste(socket, :oauth, nil))
    |> listen({:oauth, known})
    |> assign(address: {:wait, ref})
    |> push_patch(to: ~p"/n/#{network}/welcome?#{[wait: ref]}", replace: true)
  end

  # no longer offered: the form says why
  defp wait_for_email(socket), do: assign(socket, client: @default_client)

  defp create_key(socket, name) do
    %{current_actor: actor, network: network, admin: admin, client: client} = socket.assigns
    previous = socket.assigns.waiting

    input = %{
      id: Uuid.generate(),
      name: name,
      full: true,
      permissions: [],
      expires_in_days: @days,
      network: network,
      actor: actor,
      admin_of: if(admin, do: network)
    }

    case CreateApiKey.run(input) do
      # from here on the key exists: it is shown whatever the store does next
      {:ok, %{id: id, token: token}} ->
        ref = ref(actor.id, network, id, client)
        # trimmed as the domain stores it
        name = String.trim(name)

        socket
        |> revoke_unused(previous)
        |> assign(
          name: name,
          another?: false,
          error: nil,
          paste: paste(socket, :key, token)
        )
        |> listen({:key, %{id: id, name: name}})
        |> assign(address: {:key, ref})
        |> push_patch(to: ~p"/n/#{network}/welcome?#{[key: ref]}", replace: true)

      {:error, error} ->
        assign(socket,
          name: if(is_binary(name), do: String.slice(name, 0, 200), else: ""),
          error: error_message(error)
        )
    end
  end

  # ON30: the key the new one replaces goes only if nothing has used it. Read and revoked one after the other:
  # a first call that lands between the two is served and the key is revoked afterwards.
  defp revoke_unused(socket, {:key, %{id: id, name: name}}) do
    with %{last_used_at: nil, revoked_at: nil} <- Enum.find(keys(socket), &(&1.id == id)),
         {:error, _} <- RevokeApiKey.run(%{id: id, actor: socket.assigns.current_actor}) do
      not_revoked(socket, name)
    else
      _ -> socket
    end
  rescue
    exception ->
      Logger.warning("could not revoke the replaced key: #{inspect(exception.__struct__)}")
      not_revoked(socket, name)
  catch
    :exit, _reason -> not_revoked(socket, name)
  end

  defp revoke_unused(socket, _previous), do: socket

  defp not_revoked(socket, name) do
    put_flash(
      socket,
      :error,
      gettext("“%{name}” could not be revoked: revoke it on the Connect screen.", name: name)
    )
  end

  # what to paste; hidden, since it carries the key
  defp paste(socket, method, token) do
    %{client: client, network: network} = socket.assigns

    %Hidden{
      value: Clients.install(client, method, Components.mcp_url(network), token, network)
    }
  end

  # ── waiting ──────────────────────────────────────────────────────────────────────────────────

  defp listen(socket, waiting),
    do:
      socket
      |> assign(state: :listening, waiting: waiting, waited: socket.assigns.client)
      |> schedule()

  # one timer at most, and only on a live page that is waiting
  defp schedule(socket) do
    if socket.assigns.timer, do: Process.cancel_timer(socket.assigns.timer)

    timer =
      if connected?(socket) and socket.assigns[:state] == :listening,
        do: Process.send_after(self(), :poll, poll_ms())

    assign(socket, timer: timer)
  end

  defp poll_ms, do: Application.get_env(:tejente_web, :agent_poll_ms, @poll_ms)

  @impl true
  def handle_info(:poll, %{assigns: %{state: :listening}} = socket),
    do: {:noreply, socket |> look_again() |> schedule()}

  def handle_info(_message, socket), do: {:noreply, socket}

  # a store that fails now is asked again at the next look
  defp look_again(socket) do
    look(socket)
  rescue
    exception -> not_seen(socket, exception.__struct__)
  catch
    :exit, _reason -> not_seen(socket, :exit)
  end

  defp not_seen(socket, what) do
    Logger.warning("could not look for the agent: #{inspect(what)}")
    socket
  end

  # ON32: the first use of the key is written at once (`FindActorByApiKey`)
  defp look(%{assigns: %{waiting: {:key, %{id: id}}}} = socket) do
    case Enum.find(keys(socket), &(&1.id == id)) do
      %{revoked_at: nil, last_used_at: %DateTime{}} = key ->
        connected(socket, %{
          way: :key,
          name: key.name,
          permissions: gettext("Yours"),
          expires: expires(key.expires_at)
        })

      %{revoked_at: nil} ->
        socket

      _revoked_or_gone ->
        reset(socket)
    end
  end

  # ON34: any connection that was not there when the person began to wait
  defp look(%{assigns: %{waiting: {:oauth, known}}} = socket) do
    case Enum.find(connections(socket), &(&1.id not in known and is_nil(&1.revoked_at))) do
      nil ->
        socket

      connection ->
        connected(socket, %{
          way: :oauth,
          name: connection.client_name,
          permissions: scopes_word(connection.scopes),
          expires: gettext("Until you disconnect it")
        })
    end
  end

  defp look(socket), do: socket

  # ON32: the onboarding goes on, to step 2
  defp connected(socket, agent) do
    socket
    |> assign(state: :connected, agent: agent, another?: false, paste: nil)
    |> schedule()
  end

  # ── words ────────────────────────────────────────────────────────────────────────────────────

  defp default_name(member_name) do
    first = member_name |> String.split() |> List.first("")
    String.slice(gettext("%{name}'s agent", name: first), 0, 80)
  end

  defp scopes_word(scopes) do
    case ApiKeyProfiles.scopes_label(scopes) do
      :full -> gettext("Yours")
      :read -> gettext("Read only")
      :custom -> gettext("The ones you chose")
    end
  end

  defp expires(at) do
    days = div(DateTime.diff(at, DateTime.utc_now()) + 86_399, 86_400)
    ngettext("In %{count} day", "In %{count} days", days)
  end

  defp error_message({:invalid, ApiKeyName, _}),
    do: gettext("Write a name for your agent, of at most 80 characters.")

  defp error_message(error) do
    {_field, message} = DomainErrorTranslator.translate(error)
    message
  end

  # ON34: with the e-mail the consent is recorded before any call, so it only says it is connected
  defp connected_title(:key), do: gettext("Your agent is in")
  defp connected_title(:oauth), do: gettext("Your agent is connected")

  defp connected_words(%{way: :key, name: agent}, network),
    do:
      gettext("Connected. %{agent} has just entered %{network}.", agent: agent, network: network)

  defp connected_words(%{way: :oauth, name: agent}, network),
    do: gettext("Connected. %{agent} can now enter %{network}.", agent: agent, network: network)

  defp ask(client) do
    assistant =
      if client == "other", do: gettext("your assistant"), else: Clients.get(client).label

    gettext(
      "Open %{client} and ask it: “Who am I in Tejente?”. If it was already open, close it and open it again.",
      client: assistant
    )
  end

  defp first_request,
    do:
      gettext(
        "Help our network give its first useful answer: ask me what people keep asking me, propose the criteria and, once I approve them, ask the network."
      )

  # ── page ─────────────────────────────────────────────────────────────────────────────────────

  @impl true
  def render(assigns) do
    assigns =
      assign(assigns,
        form?: form?(assigns),
        # the ones that take a key first
        clients: Enum.sort_by(Clients.all(), &(&1.id in @email_only)),
        secret?: assigns.paste != nil and match?({:key, _}, assigns.waiting)
      )

    ~H"""
    <Onboarding.network_shell
      flash={@flash}
      network_name={@network_name}
      member_name={@member_name}
      step={if @state == :connected, do: 2, else: 1}
      return_to={return_to(assigns)}
    >
      <div :if={@state != :connected}>
        <h1 class="cj-page-title">{gettext("Connect your agent")}</h1>
        <p class="cj-page-intro">
          {gettext("From here on you will work from the assistant you already use.")}
        </p>
      </div>
      <div :if={@state == :connected}>
        <h1 id="agent-connected-title" class="cj-page-title" tabindex="-1" phx-mounted={JS.focus()}>
          {connected_title(@agent.way)}
        </h1>
        <p class="cj-page-intro">
          {gettext("From now on you can manage the network by talking to it.")}
        </p>
      </div>

      <%= if @secret? do %>
        <div
          id="agent-created"
          class="cj-notice cj-active"
          tabindex="-1"
          phx-mounted={JS.focus()}
        >
          ✓ {gettext("Key created for %{name}.", name: @name)}
        </div>
      <% end %>

      <div :if={@state == :listening and @paste} class="cj-agent-group">
        <span class="cj-label">{@paste.value.where}</span>
        <span :if={!@paste.value.confirmed?} id="agent-unconfirmed" class="cj-mark cj-warn">
          ! {gettext("unconfirmed")}
        </span>
        <Components.copy_box
          id="agent-paste"
          text={@paste.value.text}
          name={gettext("Copy what to paste")}
        />
        <p class="cj-small">
          {@paste.value.after}
          <span :if={@secret?}>{gettext("Copy it now: it will not be shown again.")}</span>
        </p>
      </div>

      <%!-- always on the page, so that what appears in it is announced --%>
      <div id="agent-status" class="cj-agent-status" role="status">
        <div :if={@state == :listening} id="agent-listening" class="cj-notice cj-info">
          <strong>○ {gettext("Listening. Waiting for %{name}…", name: awaited(assigns))}</strong>
          <p>{ask(@waited)}</p>
        </div>
        <div :if={@state == :connected} id="agent-connected" class="cj-notice cj-active">
          ✓ {connected_words(@agent, @network_name)}
        </div>
      </div>

      <div
        :if={@state == :listening and is_nil(@paste) and match?({:key, _}, @waiting)}
        class="cj-agent-group"
      >
        <p class="cj-small">{gettext("The key is not shown again.")}</p>
        <div :if={!@another?} class="cj-actions">
          <Cajetin.button id="agent-another" type="button" quiet phx-click="another">
            {gettext("Create another key")}
          </Cajetin.button>
        </div>
      </div>

      <form
        :if={@form?}
        id="welcome-agent-form"
        class="cj-onboarding-form"
        phx-change="change"
        phx-submit="create"
        phx-mounted={@another? && JS.focus(to: "#agent-name")}
      >
        <div class="cj-agent-group" role="group" aria-labelledby="agent-assistant">
          <strong id="agent-assistant">{gettext("Your assistant")}</strong>
          <Components.client_pills clients={@clients} selected={@client} disabled={disabled(assigns)} />
          <p :if={@email_off == :mail} class="cj-small">
            {gettext(
              "Claude and ChatGPT connect with your e-mail, and this installation does not have it set up yet."
            )}
          </p>
          <p :if={@email_off == :several} class="cj-small">
            {gettext(
              "Claude and ChatGPT connect with your e-mail, and you belong to several networks: that needs the mail of the installation, which is not set up."
            )}
          </p>
          <p :if={@email_off == :oauth} class="cj-small">
            {gettext(
              "Claude and ChatGPT connect with your e-mail, and this network does not have it turned on."
            )}
          </p>
        </div>
        <%= if @client in ~w(claude chatgpt) do %>
          <p class="cj-agent-note">
            {gettext(
              "No key to keep: you add an address and sign in with your e-mail, and there you choose what it will be able to do."
            )}
          </p>
        <% else %>
          <div class="cj-field">
            <label for="agent-name">{gettext("Name of your agent")}</label>
            <input
              type="text"
              id="agent-name"
              name="name"
              value={@name}
              maxlength="80"
              autocomplete="off"
              aria-invalid={@error && "true"}
              aria-describedby={
                if @error, do: "agent-name-error agent-name-hint", else: "agent-name-hint"
              }
            />
            <p id="agent-name-hint" class="cj-small">
              {gettext("This is how you will see it in the network. You can change it.")}
            </p>
          </div>
          <p class="cj-agent-note">
            {gettext(
              "We will create its first key, a full one: it will be able to do in this network the same as you. It expires in 90 days."
            )}
          </p>
        <% end %>
        <p :if={@another?} id="agent-replaces" class="cj-notice cj-warn">
          ! {gettext("“%{name}” will be revoked if it has never been used.", name: awaited(assigns))}
        </p>
        <Cajetin.notice :if={@error} id="agent-name-error" kind={:error}>! {@error}</Cajetin.notice>
        <div class="cj-actions">
          <Cajetin.button type="submit" phx-disable-with={gettext("Connecting…")}>
            {cond do
              @client in ~w(claude chatgpt) -> gettext("Show the address and wait")
              true -> gettext("Create key and connect")
            end}
          </Cajetin.button>
          <.later />
        </div>
      </form>

      <div :if={!@form? and @state == :listening} class="cj-actions">
        <.link
          :if={match?({:oauth, _}, @waiting)}
          id="agent-change"
          class="cj-btn cj-btn-quiet"
          patch={~p"/n/#{@network}/welcome"}
        >
          {gettext("Choose another assistant")}
        </.link>
        <.later />
      </div>

      <%= if @state == :connected do %>
        <dl id="agent-facts" class="cj-agent-facts">
          <div>
            <dt>{gettext("Agent")}</dt>
            <dd>{@agent.name}</dd>
          </div>
          <div>
            <dt>{gettext("Acts for")}</dt>
            <dd>{@member_name}</dd>
          </div>
          <div>
            <dt>{gettext("Permissions")}</dt>
            <dd>{@agent.permissions}</dd>
          </div>
          <div>
            <dt>{gettext("Expires")}</dt>
            <dd>{@agent.expires}</dd>
          </div>
        </dl>
        <div class="cj-agent-group">
          <strong>{gettext("To start, ask it this")}</strong>
          <Components.copy_box
            id="first-request"
            text={first_request()}
            name={gettext("Copy the first request")}
          />
        </div>
        <div class="cj-actions">
          <Cajetin.button id="agent-continue" type="button" phx-click="continue">
            {gettext("Continue")}
          </Cajetin.button>
        </div>
      <% end %>
    </Onboarding.network_shell>
    """
  end

  defp later(assigns) do
    ~H"""
    <Cajetin.button id="agent-later" type="button" quiet phx-click="finish">
      {gettext("I will do it later")}
    </Cajetin.button>
    """
  end

  defp awaited(%{waiting: {:key, key}}), do: key.name
  defp awaited(%{waited: client}), do: Clients.get(client).label

  # a change of language reloads the page: not while it shows a secret, nor once it has connected
  defp return_to(%{state: :connected}), do: nil
  defp return_to(%{paste: paste, waiting: {:key, _}}) when paste != nil, do: nil

  defp return_to(%{network: network, address: {kind, ref}}) when is_binary(ref),
    do: ~p"/n/#{network}/welcome?#{%{kind => ref}}"

  defp return_to(%{network: network}), do: ~p"/n/#{network}/welcome"
end
