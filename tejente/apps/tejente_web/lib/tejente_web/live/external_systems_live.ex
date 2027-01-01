defmodule TejenteWeb.ExternalSystemsLive do
  @moduledoc """
  Settings > External systems (XS1-XS13, ADR-141), for the administrators of a network: the list, the form of
  a new one and the page of each. Every event goes through a use case, which checks the administrator again.
  The page of a system also shows its last deliveries of notices (XN12, ADR-142), sends one again or a test,
  and warns when it is failing. The signing secret is shown once, kept in a function so that nothing prints it.
  """
  use TejenteWeb, :live_view

  require Logger

  alias Tejente.Knowledge.ExternalSystems.Application.{
    Change,
    ConfirmPin,
    Deliveries,
    Disable,
    Enable,
    Failing,
    Get,
    Register,
    RequestPin,
    Resend,
    RunTest,
    SendTest,
    Waiting
  }

  alias Tejente.Knowledge.ExternalSystems.Application.List, as: ListSystems
  alias Tejente.Knowledge.ExternalSystems.Domain.{Endpoint, ExternalSystem}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Networks.Memberships.Application.ListDirectory
  alias TejenteWeb.{Cajetin, ClientIp, ExternalSystemFields, Format, Mail, Net}
  alias TejenteWeb.Mail.ExternalSystemPinMail

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: gettext("External systems"),
       mail?: Mail.enabled_for?(socket.assigns.network),
       ip: ClientIp.of_socket(socket),
       secret: nil,
       busy: false,
       info: nil,
       error: nil,
       system: nil,
       systems: [],
       history: [],
       deliveries: [],
       failing: MapSet.new(),
       waiting: [],
       pin_waiting?: false,
       names: %{},
       areas: area_ids(socket.assigns.deps),
       fields: %ExternalSystemFields{}
     )}
  end

  defp area_ids(deps), do: deps.scope |> deps.areas.tree(nil) |> Enum.map(& &1.id)

  @impl true
  def handle_params(params, _uri, socket) do
    socket = assign(socket, info: nil, error: nil, busy: false)
    {:noreply, show(socket, socket.assigns.live_action, params)}
  end

  defp show(socket, :index, _params) do
    case ListSystems.run(socket.assigns.deps, socket.assigns.current_actor) do
      {:ok, systems} ->
        assign(socket,
          systems: systems,
          secret: nil,
          failing: failing(socket),
          waiting: waiting(socket)
        )

      {:error, error} ->
        refused(socket, error)
    end
  end

  # nothing to read yet, but who is no longer an administrator is sent away here too
  defp show(socket, :new, _params) do
    case ListSystems.run(socket.assigns.deps, socket.assigns.current_actor) do
      {:ok, _} -> assign(socket, fields: %ExternalSystemFields{}, secret: nil)
      {:error, error} -> refused(socket, error)
    end
  end

  defp show(socket, :show, %{"id" => id}) do
    secret =
      case socket.assigns.secret do
        {^id, _} = kept -> kept
        _ -> nil
      end

    socket = assign(socket, secret: secret, system: nil)
    socket = load(socket, id)

    case socket.assigns.system do
      nil -> socket
      system -> assign(socket, fields: ExternalSystemFields.of(system))
    end
  end

  defp load(socket, id) do
    case Get.run(socket.assigns.deps, socket.assigns.current_actor, %{id: id}) do
      {:ok, %{system: system, history: history, pin_waiting?: waiting?}} ->
        assign(socket,
          system: system,
          history: history,
          pin_waiting?: waiting?,
          names: names(socket),
          deliveries: deliveries(socket, id),
          failing: failing(socket)
        )

      {:error, error} ->
        refused(socket, error)
    end
  end

  # who is no longer an administrator was refused by the read before these
  defp deliveries(socket, id) do
    case Deliveries.run(socket.assigns.deps, socket.assigns.current_actor, %{id: id}) do
      {:ok, %{deliveries: deliveries}} -> deliveries
      _ -> []
    end
  end

  defp failing(socket) do
    case Failing.run(socket.assigns.deps, socket.assigns.current_actor, %{}) do
      {:ok, %{failing: failing}} -> failing
      _ -> MapSet.new()
    end
  end

  defp waiting(socket) do
    case Waiting.run(socket.assigns.deps, socket.assigns.current_actor) do
      {:ok, %{waiting: waiting}} -> waiting
      _ -> []
    end
  end

  defp waiting_text(waiting) do
    names = Enum.map_join(waiting, ", ", & &1.name)

    if Enum.any?(waiting, & &1.used?),
      do:
        gettext(
          "Waiting to be confirmed, and used by workflows: %{names}. Nothing is sent to them until then.",
          names: names
        ),
      else:
        gettext("Waiting to be confirmed: %{names}. Nothing is sent to them until then.",
          names: names
        )
  end

  defp names(socket) do
    case ListDirectory.run(%{
           actor: socket.assigns.current_actor,
           network: socket.assigns.network
         }) do
      {:ok, %{members: members}} -> Map.new(members, &{&1.actor_id, &1.name})
      _ -> %{}
    end
  end

  # no longer theirs to administer (demoted with the page open): away, as the other pages of the administrators
  defp refused(socket, %DomainError{code: code}) when code in [:forbidden, :unknown_actor] do
    socket
    |> put_flash(
      :error,
      dgettext("errors", "Only the administrators of the network can enter there.")
    )
    |> redirect(to: ~p"/n/#{socket.assigns.network}")
  end

  defp refused(socket, %DomainError{code: :not_found}) do
    socket
    |> put_flash(:error, dgettext("errors", "Not found."))
    |> push_navigate(to: ~p"/n/#{socket.assigns.network}/settings/systems")
  end

  defp refused(socket, error), do: assign(socket, error: describe(error), info: nil)

  # ------------------------------------------------------------------ events

  @impl true
  def handle_event("change", %{"system" => params}, socket),
    do:
      {:noreply,
       assign(socket, fields: ExternalSystemFields.written(socket.assigns.fields, params))}

  def handle_event(_event, _params, %{assigns: %{busy: true}} = socket), do: {:noreply, socket}

  def handle_event("register", %{"system" => params}, socket) do
    fields = ExternalSystemFields.written(socket.assigns.fields, params)
    socket = assign(socket, fields: fields, info: nil, error: nil)

    cmd = %{
      name: fields.name,
      url: fields.address,
      areas: ExternalSystemFields.areas(fields),
      ip: socket.assigns.ip,
      mail?: socket.assigns.mail?
    }

    guarded(socket, fn -> register(socket, cmd) end)
  end

  # what follows is of the page of a system: the list and the form of a new one have none
  def handle_event(event, _params, %{assigns: %{system: nil}} = socket) when event != "register",
    do: {:noreply, socket}

  def handle_event("save", %{"system" => params}, socket) do
    fields = ExternalSystemFields.written(socket.assigns.fields, params)
    socket = assign(socket, fields: fields, info: nil, error: nil)

    change(socket, %{
      name: fields.name,
      url: fields.address,
      areas: ExternalSystemFields.areas(fields)
    })
  end

  def handle_event("new_secret", _params, socket),
    do: change(assign(socket, info: nil, error: nil), %{new_secret?: true})

  def handle_event("pin", _params, socket) do
    cmd = %{id: socket.assigns.system.id, ip: socket.assigns.ip, mail?: socket.assigns.mail?}

    case RequestPin.run(socket.assigns.deps, socket.assigns.current_actor, cmd) do
      {:ok, %{delivery: delivery}} ->
        send_pin(socket, delivery)
        socket = load(socket, socket.assigns.system.id)

        {:noreply,
         assign(socket,
           error: nil,
           info: gettext("We have sent a PIN to %{email}.", email: delivery.to)
         )}

      {:error, error} ->
        {:noreply, refused(socket, error)}
    end
  end

  def handle_event("confirm", %{"pin" => pin}, socket) when is_binary(pin),
    do: {:noreply, outside(socket, ConfirmPin, %{pin: String.trim(pin)})}

  def handle_event("test", _params, socket), do: {:noreply, outside(socket, RunTest, %{})}

  def handle_event("enable", _params, socket), do: {:noreply, outside(socket, Enable, %{})}

  def handle_event("send_test", _params, socket),
    do: {:noreply, outside(socket, SendTest, %{})}

  def handle_event("send_again", %{"delivery" => delivery}, socket) do
    %{deps: deps, current_actor: actor, system: system} = socket.assigns

    case Resend.run(deps, actor, %{id: system.id, delivery: delivery}) do
      {:ok, _} ->
        socket = socket |> assign(error: nil) |> load(system.id)
        {:noreply, assign(socket, info: gettext("Queued again: it is sent in a moment."))}

      {:error, error} ->
        {:noreply, refused(socket, error)}
    end
  end

  def handle_event("disable", _params, socket) do
    %{deps: deps, current_actor: actor, system: system} = socket.assigns

    case Disable.run(deps, actor, %{id: system.id}) do
      {:ok, _} ->
        socket = socket |> assign(secret: nil, error: nil) |> load(system.id)
        {:noreply, assign(socket, info: gettext("Disabled: nothing is sent to it."))}

      {:error, error} ->
        {:noreply, refused(socket, error)}
    end
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp register(socket, cmd) do
    case Register.run(socket.assigns.deps, socket.assigns.current_actor, cmd) do
      {:ok, %{system: system, secret: secret, delivery: delivery}} ->
        send_pin(socket, delivery)

        {:noreply,
         socket
         |> assign(secret: {system.id, secret})
         |> push_patch(to: ~p"/n/#{socket.assigns.network}/settings/systems/#{system.id}")}

      {:error, error} ->
        {:noreply, refused(socket, error)}
    end
  end

  # XS11: a crash here would report the event, with the address as it was typed
  defp guarded(socket, fun) do
    fun.()
  rescue
    exception -> failed(socket, exception.__struct__)
  catch
    kind, _ -> failed(socket, kind)
  end

  # nothing of what was raised is logged: it may hold what was typed
  defp failed(socket, what) do
    Logger.error("A change of an external system crashed: #{inspect(what)}")
    {:noreply, assign(socket, error: describe(:failed), info: nil)}
  end

  defp change(socket, changes), do: guarded(socket, fn -> write(socket, changes) end)

  defp write(socket, changes) do
    %{deps: deps, current_actor: actor, system: system} = socket.assigns
    cmd = Map.merge(changes, %{id: system.id, ip: socket.assigns.ip, mail?: socket.assigns.mail?})

    case Change.run(deps, actor, cmd) do
      {:ok, %{secret: secret, delivery: delivery}} ->
        if delivery, do: send_pin(socket, delivery)
        socket = load(socket, system.id)
        socket = if secret, do: assign(socket, secret: {system.id, secret}), else: socket

        {:noreply,
         assign(socket,
           fields: ExternalSystemFields.of(socket.assigns.system),
           info: saved(delivery)
         )}

      {:error, error} ->
        {:noreply, refused(socket, error)}
    end
  end

  defp saved(nil), do: gettext("Saved.")
  defp saved(delivery), do: gettext("We have sent a PIN to %{email}.", email: delivery.to)

  # the test calls the system: off the page. What a crash says may hold the PIN or the address
  defp outside(socket, use_case, cmd) do
    %{deps: deps, current_actor: actor, system: system} = socket.assigns
    cmd = Map.put(cmd, :id, system.id)
    hidden = fn -> cmd end

    socket
    |> assign(busy: true, info: nil, error: nil)
    |> start_async(:outside, fn ->
      try do
        use_case.run(deps, actor, hidden.())
      rescue
        _ -> {:error, :failed}
      end
    end)
  end

  @impl true
  def handle_async(:outside, {:ok, {:ok, result}}, socket),
    do: {:noreply, socket |> settled() |> say(result)}

  def handle_async(:outside, {:ok, {:error, error}}, socket) do
    socket = settled(socket)

    if socket.redirected,
      do: {:noreply, socket},
      else: {:noreply, refused(socket, error)}
  end

  def handle_async(:outside, {:exit, _}, socket),
    do: {:noreply, assign(settled(socket), error: describe(:failed))}

  # what the page would not show by itself: that no test left, that its answer does not count, or what a
  # test of an active system was answered, which is not kept
  defp say(socket, %{outcome: outcome} = result) when not is_map_key(result, :system),
    do: said_test(socket, outcome)

  defp say(socket, %{outcome: nil}),
    do:
      assign(socket,
        info: gettext("Enabled. No test was sent: a PIN has to be confirmed first.")
      )

  defp say(socket, %{outcome: %{result: :changed}}),
    do:
      assign(socket,
        error:
          gettext(
            "The system changed while the test was out, so its answer does not count. Look at it as it is now and test it again."
          )
      )

  defp say(socket, _result), do: socket

  defp said_test(socket, %{result: :ok, status: status}),
    do: assign(socket, info: gettext("The test arrived: it answered %{status}.", status: status))

  defp said_test(socket, %{result: :status, status: status}),
    do: assign(socket, error: gettext("It answered %{status} to the test.", status: status))

  defp said_test(socket, outcome), do: assign(socket, error: test_text(outcome))

  # what the system is now: the PIN may have been taken and the test refused, or the reverse
  defp settled(%{assigns: %{system: nil}} = socket), do: assign(socket, busy: false)

  defp settled(socket), do: socket |> assign(busy: false) |> load(socket.assigns.system.id)

  @impl true
  def handle_info(_message, socket), do: {:noreply, socket}

  # ML2: after the use case returned, outside the request. Never logged.
  defp send_pin(socket, delivery) do
    Mail.deliver_later_for(
      socket.assigns.network,
      ExternalSystemPinMail.build(%{
        to: delivery.to,
        pin: delivery.pin,
        system_name: delivery.system_name,
        host: delivery.host,
        network_name: socket.assigns.network_name,
        locale: Mail.recipient_locale(delivery.to, Gettext.get_locale(TejenteWeb.Gettext))
      })
    )
  end

  # ------------------------------------------------------------------ texts

  defp describe(%DomainError{code: :invalid_pin}),
    do: gettext("The PIN is not valid. It may have expired: ask for another one.")

  defp describe(%DomainError{code: :rate_limited, message: "Too many tests"}),
    do: gettext("Too many tests: at most 10 an hour for a system. Wait a while.")

  defp describe(%DomainError{code: :rate_limited}),
    do: gettext("Too many PINs have been asked for. Wait a while and try again.")

  defp describe(%DomainError{code: :name_taken}),
    do: gettext("Another system of this network has that name.")

  defp describe(%DomainError{code: :limit_reached}),
    do: gettext("A network can have at most 20 external systems.")

  defp describe(%DomainError{code: :invalid_transition, message: "That system is not told" <> _}),
    do: gettext("The system may not be told of the area of that case now.")

  defp describe(%DomainError{
         code: :invalid_transition,
         message: "That notice is being sent" <> _
       }),
       do: gettext("That notice is being sent right now. Try again in a minute.")

  defp describe(%DomainError{code: :unreadable}), do: unreadable_text()

  defp describe(%DomainError{code: :insecure_address}),
    do: gettext("The address has to start with https://.")

  defp describe(%DomainError{code: :mail_unavailable}),
    do: gettext("Without mail there is no PIN, so nothing can be confirmed.")

  defp describe(%DomainError{code: :invalid_input, details: %{field: :name}}),
    do: gettext("Write a name of at most 80 characters.")

  defp describe(%DomainError{code: :invalid_input, details: %{field: :url}}),
    do: gettext("The address is not valid: write it whole, with no user or password in it.")

  defp describe(%DomainError{code: :invalid_input, details: %{field: :areas}}),
    do: gettext("Choose at least one area, or all of them.")

  defp describe(%DomainError{} = error), do: Net.message(error)
  defp describe(_other), do: Net.message(:other)

  defp state_text(:pending), do: pgettext("external system", "Pending")
  defp state_text(:active), do: pgettext("external system", "Active")
  defp state_text(:disabled), do: pgettext("external system", "Disabled")

  defp state_class(:active), do: "cj-ok"
  defp state_class(_), do: "cj-warn"

  defp state_symbol(:active), do: "✓"
  defp state_symbol(:pending), do: "!"
  defp state_symbol(:disabled), do: "×"

  defp areas_text(:all), do: gettext("All areas")
  defp areas_text([]), do: gettext("No area")
  defp areas_text(areas), do: Enum.join(areas, ", ")

  defp test_text(%{result: :ok}), do: gettext("It answered 200.")

  defp test_text(%{result: :status, status: status}),
    do: gettext("It answered %{status}; only 200 confirms it.", status: status)

  defp test_text(%{result: :timeout}), do: gettext("It did not answer in time.")

  defp test_text(%{result: :certificate}),
    do: gettext("The certificate of the server is not valid for its name.")

  defp test_text(%{result: :refused_address}),
    do: gettext("The address is not on the public internet, so it cannot be used.")

  defp test_text(%{result: :insecure}), do: gettext("The address has to start with https://.")
  defp test_text(%{result: :unresolved}), do: gettext("The name of the server has no address.")
  defp test_text(%{result: :unreachable}), do: gettext("Cannot connect to the server.")

  defp test_text(%{result: :unreadable}), do: unreadable_text()

  defp test_text(_), do: gettext("The server gave no answer that could be read.")

  defp unreadable_text,
    do:
      gettext(
        "The stored address cannot be read any more: write the address again and save. A new signing secret comes with it."
      )

  defp action_text(:registered), do: pgettext("external system history", "Registered")
  defp action_text(:confirmed), do: pgettext("external system history", "Confirmed")
  defp action_text(:changed), do: pgettext("external system history", "Changed")
  defp action_text(:disabled), do: pgettext("external system history", "Disabled")
  defp action_text(:enabled), do: pgettext("external system history", "Enabled")

  defp delivery_text(%{state: :waiting, result: nil}),
    do: pgettext("external system delivery", "Waiting")

  defp delivery_text(%{state: :waiting} = d),
    do: gettext("Waiting to be tried again: %{why}", why: result_text(d))

  defp delivery_text(delivery), do: result_text(delivery)

  defp result_text(%{result: :delivered, status: status}),
    do: gettext("Delivered: it answered %{status}.", status: status)

  defp result_text(%{result: :http, status: status}),
    do: gettext("It answered %{status}.", status: status)

  defp result_text(%{result: :unreachable}), do: gettext("Cannot connect to the server.")
  defp result_text(%{result: :unreadable}), do: gettext("The stored address cannot be read.")
  defp result_text(%{result: :error}), do: gettext("Tejente could not send it.")
  defp result_text(%{result: :expired}), do: gettext("Dropped after 48 hours of trying.")
  defp result_text(%{result: :disabled}), do: gettext("Dropped: the system was disabled.")
  defp result_text(%{result: :area}), do: gettext("Dropped: its area is not allowed.")

  # ------------------------------------------------------------------ render

  @impl true
  def render(%{live_action: :index} = assigns) do
    ~H"""
    <Layouts.net flash={@flash} active={:admin} {net_assigns(assigns)}>
      <p class="cj-label">
        <.link id="back" navigate={~p"/n/#{@network}/settings"}>{gettext("← Settings")}</.link>
      </p>
      <Cajetin.page_header
        title={gettext("External systems")}
        intro={gettext("Systems outside Tejente that may receive the cases of this network.")}
      >
        <:actions>
          <Cajetin.button id="new-system" navigate={~p"/n/#{@network}/settings/systems/new"}>
            {gettext("Register a system")}
          </Cajetin.button>
        </:actions>
      </Cajetin.page_header>

      <.no_mail :if={!@mail?} network={@network} />
      <Cajetin.notice :if={@error} id="system-error" kind={:error}>! {@error}</Cajetin.notice>
      <Cajetin.notice :if={@waiting != []} id="systems-waiting" kind={:warn}>
        ! {waiting_text(@waiting)}
      </Cajetin.notice>

      <Cajetin.empty :if={@systems == []}>
        <p id="no-systems">{gettext("No external system yet.")}</p>
      </Cajetin.empty>

      <ul :if={@systems != []} id="systems" class="cj-checks cj-card">
        <li :for={system <- @systems} id={"system-" <> system.id}>
          <div class="cj-check-body">
            <strong>
              <.link navigate={~p"/n/#{@network}/settings/systems/#{system.id}"}>
                {system.name}
              </.link>
            </strong>
            <span class="cj-small">
              {Endpoint.host(ExternalSystem.current(system))} · {areas_text(
                ExternalSystem.current(system).areas
              )}
            </span>
          </div>
          <span :if={MapSet.member?(@failing, system.id)} class="cj-mark cj-warn px-2 py-0.5 text-xs">
            ! {gettext("Failing")}
          </span>
          <.state_mark state={ExternalSystem.state(system)} />
        </li>
      </ul>
    </Layouts.net>
    """
  end

  def render(%{live_action: :new} = assigns) do
    ~H"""
    <Layouts.net flash={@flash} active={:admin} {net_assigns(assigns)}>
      <p class="cj-label">
        <.link id="back" navigate={~p"/n/#{@network}/settings/systems"}>
          {gettext("← External systems")}
        </.link>
      </p>
      <Cajetin.page_header
        title={gettext("Register a system")}
        intro={
          gettext(
            "You get a PIN by e-mail; then Tejente sends a test to the address, which has to answer 200."
          )
        }
      />

      <.no_mail :if={!@mail?} network={@network} />
      <Cajetin.notice :if={@error} id="system-error" kind={:error}>! {@error}</Cajetin.notice>

      <.form
        :if={@mail?}
        for={%{}}
        as={:system}
        id="system-form"
        phx-change="change"
        phx-submit="register"
        autocomplete="off"
        class="cj-card cj-pad cj-stack"
      >
        <.system_fields fields={@fields} areas={@areas} />
        <div class="cj-actions">
          <Cajetin.button id="register" type="submit" disabled={@read_only}>
            {gettext("Register and send the PIN")}
          </Cajetin.button>
          <.read_only :if={@read_only} />
        </div>
      </.form>
    </Layouts.net>
    """
  end

  def render(%{system: nil} = assigns) do
    ~H"""
    <Layouts.net flash={@flash} active={:admin} {net_assigns(assigns)}>
      <h1 class="cj-page-title">{gettext("External systems")}</h1>
    </Layouts.net>
    """
  end

  def render(assigns) do
    system = assigns.system

    assigns =
      assign(assigns,
        state: ExternalSystem.state(system),
        current: ExternalSystem.current(system),
        in_use: ExternalSystem.in_use(system),
        needs_pin?: not system.disabled and ExternalSystem.needs_pin?(system),
        waits_test?: not system.disabled and system.draft != nil and system.draft.pin_at != nil,
        enable_tests?: system.draft == nil or system.draft.pin_at != nil
      )

    ~H"""
    <Layouts.net flash={@flash} active={:admin} {net_assigns(assigns)}>
      <p class="cj-label">
        <.link id="back" navigate={~p"/n/#{@network}/settings/systems"}>
          {gettext("← External systems")}
        </.link>
      </p>
      <Cajetin.page_header title={@system.name} />

      <Cajetin.notice :if={@info} id="system-info" kind={:ok}>✓ {@info}</Cajetin.notice>
      <Cajetin.notice :if={@error} id="system-error" kind={:error}>! {@error}</Cajetin.notice>
      <.no_mail :if={!@mail?} network={@network} />

      <Cajetin.notice :if={MapSet.member?(@failing, @system.id)} id="failing" kind={:warn}>
        ! {gettext("It is failing: its last delivery was not received. See the deliveries below.")}
      </Cajetin.notice>

      <section
        :if={@system.waits_confirmation and not @system.disabled}
        id="waiting-confirmation"
        class="cj-card cj-pad cj-stack"
        aria-labelledby="waiting-title"
      >
        <h2 id="waiting-title" class="font-bold">{gettext("Waiting to be confirmed")}</h2>
        <p>
          {gettext(
            "It came with an imported network and was never confirmed here: nothing is sent to it. Make its signing secret and put it in your system, as the old one did not travel; then confirm the PIN, and Tejente sends it a test."
          )}
        </p>
        <div :if={!@secret} class="cj-actions">
          <Cajetin.button
            id="make-secret"
            type="button"
            phx-click="new_secret"
            disabled={@busy or @read_only or !@mail?}
          >
            {gettext("Make the signing secret")}
          </Cajetin.button>
        </div>
      </section>

      <section
        :if={@secret}
        id="secret"
        class="cj-card cj-pad cj-stack"
        aria-labelledby="secret-title"
      >
        <h2 id="secret-title" class="font-bold">{gettext("Signing secret")}</h2>
        <p id="secret-value" class="cj-check-command" style="overflow-wrap: anywhere">
          {elem(@secret, 1).()}
        </p>
        <p class="cj-small">
          {gettext("Keep it in your system now: it is not shown again.")}
        </p>
      </section>

      <section class="cj-card cj-pad cj-stack" aria-labelledby="state-title" data-system={@system.id}>
        <h2 id="state-title" class="font-bold">{gettext("Now")}</h2>
        <p id="system-state"><.state_mark state={@state} /></p>
        <p :if={@state == :pending and @in_use} id="in-use" class="cj-small">
          {gettext(
            "While the change is confirmed, what was confirmed before goes on: %{host}, areas: %{areas}.",
            host: Endpoint.host(@in_use),
            areas: areas_text(@in_use.areas)
          )}
        </p>
        <p :if={@system.last_test} id="last-test">
          {gettext("Last test, %{when}:", when: Format.datetime(@system.last_test.at))}
          {test_text(@system.last_test)}
        </p>
        <p :if={@busy} id="testing" role="status">{gettext("Sending the test…")}</p>

        <form
          :if={@needs_pin? and @pin_waiting?}
          id="pin-form"
          phx-submit="confirm"
          class="cj-stack"
          autocomplete="off"
        >
          <Cajetin.field
            id="pin"
            name="pin"
            label={gettext("The PIN we sent to your e-mail")}
            inputmode="numeric"
            maxlength="6"
            autocomplete="one-time-code"
            required
          />
          <div class="cj-actions">
            <Cajetin.button id="confirm" type="submit" disabled={@busy or @read_only}>
              {gettext("Confirm and send the test")}
            </Cajetin.button>
            <.send_pin_button disabled={@busy or @read_only or !@mail?}>
              {gettext("Send another PIN")}
            </.send_pin_button>
          </div>
        </form>

        <div :if={@needs_pin? and !@pin_waiting?} id="no-pin" class="cj-stack">
          <p>
            {gettext(
              "No test is sent until a PIN is confirmed, and none is waiting for you: a PIN lasts 10 minutes and ends at the fifth wrong attempt."
            )}
          </p>
          <div class="cj-actions">
            <.send_pin_button disabled={@busy or @read_only or !@mail?}>
              {gettext("Send me a PIN")}
            </.send_pin_button>
          </div>
        </div>

        <div :if={@waits_test?} class="cj-actions">
          <Cajetin.button id="run-test" type="button" phx-click="test" disabled={@busy or @read_only}>
            {gettext("Send the test again")}
          </Cajetin.button>
        </div>

        <div :if={@in_use} class="cj-actions">
          <Cajetin.button
            id="send-test"
            type="button"
            quiet
            phx-click="send_test"
            disabled={@busy or @read_only}
          >
            {gettext("Send a test")}
          </Cajetin.button>
        </div>
      </section>

      <.form
        for={%{}}
        as={:system}
        id="system-form"
        phx-change="change"
        phx-submit="save"
        autocomplete="off"
        class="cj-card cj-pad cj-stack"
      >
        <h2 class="font-bold">{gettext("Change it")}</h2>
        <.system_fields fields={@fields} areas={@areas} />
        <p class="cj-small">
          {gettext(
            "Another address, a new secret and more areas ask for a PIN and a test. The name and fewer areas apply at once."
          )}
        </p>
        <div class="cj-actions">
          <Cajetin.button id="save" type="submit" disabled={@busy or @read_only}>
            {gettext("Save")}
          </Cajetin.button>
          <Cajetin.button
            id="new-secret"
            type="button"
            quiet
            phx-click="new_secret"
            disabled={@busy or @read_only}
          >
            {gettext("New secret")}
          </Cajetin.button>
          <Cajetin.button
            :if={!@system.disabled}
            id="disable"
            type="button"
            quiet
            danger
            phx-click="disable"
            disabled={@busy or @read_only}
          >
            {gettext("Disable")}
          </Cajetin.button>
          <Cajetin.button
            :if={@system.disabled}
            id="enable"
            type="button"
            quiet
            phx-click="enable"
            disabled={@busy or @read_only}
          >
            {if @enable_tests?,
              do: gettext("Enable and send the test"),
              else: pgettext("external system", "Enable")}
          </Cajetin.button>
          <.read_only :if={@read_only} />
        </div>
        <p :if={@system.disabled and !@enable_tests?} id="enable-note" class="cj-small">
          {gettext("Enabling it sends no test: it stays pending until a PIN is confirmed.")}
        </p>
      </.form>

      <section class="cj-card cj-pad cj-stack" aria-labelledby="deliveries-title">
        <h2 id="deliveries-title" class="font-bold">{gettext("Deliveries")}</h2>
        <p :if={@deliveries == []} id="no-deliveries" class="cj-small">
          {gettext("Nothing sent to it yet.")}
        </p>
        <ul :if={@deliveries != []} id="deliveries" class="cj-checks">
          <li :for={delivery <- @deliveries}>
            <div class="cj-check-body">
              <strong style="overflow-wrap: anywhere">{delivery.event}</strong>
              <span class="cj-small">
                <.link navigate={~p"/n/#{@network}/cases/#{delivery.case_id}"}>
                  {delivery.case_id}
                </.link>
                · {Format.datetime(delivery.tried_at || delivery.queued_at)} · {ngettext(
                  "%{count} attempt",
                  "%{count} attempts",
                  delivery.attempts
                )}
              </span>
              <span class="cj-small">{delivery_text(delivery)}</span>
            </div>
            <Cajetin.button
              type="button"
              quiet
              phx-click="send_again"
              phx-value-delivery={delivery.id}
              disabled={@busy or @read_only}
            >
              {gettext("Send again")}
            </Cajetin.button>
          </li>
        </ul>
      </section>

      <section class="cj-card cj-pad cj-stack" aria-labelledby="history-title">
        <h2 id="history-title" class="font-bold">{gettext("History")}</h2>
        <ul id="history" class="cj-checks">
          <li :for={entry <- @history}>
            <div class="cj-check-body">
              <strong>{action_text(entry.action)}</strong>
              <span class="cj-small">
                {Map.get(@names, entry.actor, entry.actor)} · {Format.datetime(entry.at)}
              </span>
            </div>
          </li>
        </ul>
      </section>
    </Layouts.net>
    """
  end

  attr :disabled, :boolean, required: true
  slot :inner_block, required: true

  defp send_pin_button(assigns) do
    ~H"""
    <Cajetin.button id="resend-pin" type="button" quiet phx-click="pin" disabled={@disabled}>
      {render_slot(@inner_block)}
    </Cajetin.button>
    """
  end

  attr :state, :atom, required: true

  defp state_mark(assigns) do
    ~H"""
    <span class={["cj-mark px-2 py-0.5 text-xs", state_class(@state)]}>
      {state_symbol(@state)} {state_text(@state)}
    </span>
    """
  end

  attr :network, :string, required: true

  defp no_mail(assigns) do
    ~H"""
    <Cajetin.notice id="no-mail" kind={:warn}>
      ! {gettext(
        "Neither this network nor the installation can send mail, so no system can be confirmed."
      )}
      <.link navigate={~p"/n/#{@network}/settings/email"}>{gettext("Set up the e-mail")}</.link>
    </Cajetin.notice>
    """
  end

  defp read_only(assigns) do
    ~H"""
    <span class="cj-label">{gettext("The network is suspended: read only.")}</span>
    """
  end

  attr :fields, ExternalSystemFields, required: true
  attr :areas, :list, required: true

  defp system_fields(assigns) do
    ~H"""
    <Cajetin.field
      id="system_name"
      name="system[name]"
      label={gettext("Name")}
      value={@fields.name}
      maxlength="80"
      required
    />
    <Cajetin.field
      id="system_address"
      name="system[address]"
      type="url"
      label={gettext("Address")}
      value={@fields.address}
      placeholder="https://example.com/hooks/tejente"
      maxlength="2000"
      required
    />
    <fieldset class="cj-stack" style="border: 0; margin: 0; padding: 0">
      <legend class="font-bold">{gettext("Areas it is allowed")}</legend>
      <label style="display: flex; gap: 8px; align-items: center">
        <input type="radio" name="system[scope]" value="all" checked={@fields.scope != "list"} />
        {gettext("All areas")}
      </label>
      <label style="display: flex; gap: 8px; align-items: center">
        <input type="radio" name="system[scope]" value="list" checked={@fields.scope == "list"} />
        {gettext("Only the areas chosen here")}
      </label>
      <input type="hidden" name="system[areas][]" value="" />
      <div :if={@fields.scope == "list"} id="system-areas" class="cj-row">
        <label :for={area <- @areas} style="display: flex; gap: 8px; align-items: center">
          <input
            type="checkbox"
            name="system[areas][]"
            value={area}
            checked={area in @fields.areas}
          />
          <span style="overflow-wrap: anywhere">{area}</span>
        </label>
      </div>
    </fieldset>
    """
  end
end
