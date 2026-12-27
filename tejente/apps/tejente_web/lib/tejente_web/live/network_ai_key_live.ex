defmodule TejenteWeb.NetworkAiKeyLive do
  @moduledoc """
  The OpenRouter key of a network (AIK1, AIK2, AIK4, AIK6), for its administrators: which key pays its AI, whether the
  instance demands one of its own, why the one it has fails, what its AI credit had, used and has left (OR19) — never
  the cap of the instance — and the form. «Test and save» asks OpenRouter for the
  key and each model once, and saves only if they answer. The key is never shown, only its last four characters, and
  is not kept in the state of the page. Each use case checks the admin flag again.
  """
  use TejenteWeb, :live_view

  alias Tejente.Networks.Settings.Application.{
    GetNetworkAiKey,
    RemoveNetworkAiKey,
    SaveNetworkAiKey
  }

  alias TejenteWeb.{AiCredit, Cajetin, Format, NetworkAiKey, PubSubRelay}
  alias TejenteWeb.Mail.TestLimit

  @tests_per_hour 10

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(
       page_title: gettext("AI"),
       key: nil,
       required?: false,
       credit: nil,
       testing: false,
       info: nil,
       error: nil,
       version: 0
     )
     |> load()}
  end

  # no longer theirs to administer, or the network gone: away, as the other pages of the administrators
  defp load(socket) do
    case GetNetworkAiKey.run(base(socket)) do
      {:ok, %{key: key, required?: required?, credit: terms}} ->
        credit = terms && AiCredit.of(socket.assigns.network, terms, key != nil)
        assign(socket, key: key, required?: required?, credit: credit)

      {:error, _} ->
        socket
        |> put_flash(
          :error,
          dgettext("errors", "Only the administrators of the network can enter there.")
        )
        |> redirect(to: ~p"/n/#{socket.assigns.network}")
    end
  end

  defp base(socket), do: %{actor: socket.assigns.current_actor, network: socket.assigns.network}

  @impl true
  def handle_event("save", _params, %{assigns: %{testing: true}} = socket), do: {:noreply, socket}

  def handle_event("save", %{"ai" => %{"secret_value" => secret}}, socket) do
    %{network: network, member: %{id: member}} = socket.assigns
    input = Map.put(base(socket), :test, &test(network, member, &1))
    hidden = fn -> secret end

    {:noreply,
     socket
     |> assign(testing: true, info: nil, error: nil)
     |> start_async(:save, fn -> save(input, hidden) end)}
  end

  def handle_event("stop", _params, socket) do
    case RemoveNetworkAiKey.run(base(socket)) do
      :ok -> {:noreply, changed(socket, gettext("Removed."))}
      {:error, error} -> {:noreply, assign(socket, error: describe(error), info: nil)}
    end
  end

  # nothing of what fails here may reach a crash report, which would carry the key
  defp save(input, secret) do
    SaveNetworkAiKey.run(Map.put(input, :secret, secret.()))
  rescue
    _ -> {:error, :failed}
  end

  defp test(network, member, secret) do
    now = System.monotonic_time(:second)

    case TestLimit.take({:network_ai_key, network}, now, @tests_per_hour) do
      :ok -> NetworkAiKey.check(network, member, secret)
      {:error, seconds} -> {:error, {:limited, div(seconds + 59, 60)}}
    end
  end

  # the other open screens of the network drop or show their notice too
  defp changed(socket, info) do
    PubSubRelay.network_changed(socket.assigns.network)
    socket |> load() |> assign(info: info, error: nil, version: socket.assigns.version + 1)
  end

  @impl true
  def handle_async(:save, {:ok, :ok}, socket) do
    info = gettext("OpenRouter accepted the key: saved. The next AI calls are paid with it.")
    {:noreply, socket |> assign(testing: false) |> changed(info)}
  end

  def handle_async(:save, {:ok, {:error, error}}, socket),
    do: {:noreply, assign(socket, testing: false, error: describe(error))}

  def handle_async(:save, {:exit, _}, socket),
    do: {:noreply, assign(socket, testing: false, error: describe(:failed))}

  @impl true
  def handle_info({:domain_event, _}, socket), do: {:noreply, load(socket)}
  def handle_info({:network_changed, _}, socket), do: {:noreply, load(socket)}
  def handle_info(_message, socket), do: {:noreply, socket}

  # ------------------------------------------------------------------ texts

  defp describe({:invalid, _, :secret}),
    do: gettext("That is not an OpenRouter key. Copy it whole, with no spaces inside.")

  defp describe({:test_failed, {:limited, minutes}}),
    do:
      ngettext(
        "Too many tests: at most 10 an hour in a network. Wait %{count} minute.",
        "Too many tests: at most 10 an hour in a network. Wait %{count} minutes.",
        minutes
      )

  defp describe({:test_failed, {step, reason}}),
    do: gettext("Nothing has been saved. %{reason}", reason: NetworkAiKey.reason(step, reason))

  defp describe({:forbidden, _}), do: gettext("You are not allowed to administer this network.")
  defp describe({:network_suspended, _}), do: gettext("The network is suspended: read only.")
  defp describe({:network_deleted, _}), do: gettext("The network no longer exists.")
  defp describe(_other), do: gettext("It could not be saved.")

  defp stored_text("unreadable"),
    do: gettext("The stored password or key cannot be read any more: write it again.")

  defp stored_text("rejected_key"), do: NetworkAiKey.reason(:key, :rejected_key)
  defp stored_text("no_credit"), do: NetworkAiKey.reason(:key, :no_credit)
  defp stored_text(_refused), do: NetworkAiKey.reason(:key, :refused)

  defp state(%{failure: nil}, _required?, _credit), do: :own
  defp state(%{}, _required?, _credit), do: :failing
  defp state(nil, _required?, %{state: :in_use}), do: :credit
  defp state(nil, _required?, %{state: :spent}), do: :credit_spent
  defp state(nil, _required?, %{state: :capped}), do: :credit_capped
  defp state(nil, _required?, %{}), do: :credit_unknown
  defp state(nil, true, nil), do: :missing
  defp state(nil, false, nil), do: :instance

  defp state_text(:own), do: gettext("the network pays its AI with its own key")
  defp state_text(:failing), do: gettext("the key of the network does not work")
  defp state_text(:missing), do: gettext("setup pending: the key of the network is missing")
  defp state_text(:instance), do: gettext("the instance pays the AI of this network")
  defp state_text(:credit), do: gettext("its AI is paid with a credit of the instance")

  defp state_text(:credit_spent),
    do: gettext("the AI credit of this network is spent: its AI is stopped")

  defp state_text(:credit_capped),
    do: gettext("its AI is stopped by the monthly limit of the instance")

  defp state_text(:credit_unknown),
    do: gettext("the AI credit of this network cannot be checked now")

  defp credit_text(%{state: :in_use}),
    do:
      gettext(
        "In use. When it is spent, the AI stops; with its own OpenRouter key the network goes on."
      )

  defp credit_text(%{state: :spent}),
    do: gettext("Spent. To go on, add your own OpenRouter key below.")

  defp credit_text(%{state: :capped}),
    do:
      gettext(
        "Stopped by the monthly limit of the instance. To go on now, add your own OpenRouter key below; the credit is used again when the limit allows it, at the latest next month."
      )

  defp credit_text(%{state: :unknown}),
    do: gettext("It cannot be checked now, so nothing is sent. Try again later.")

  defp credit_text(%{state: :own_key, without_key: :spent}),
    do: gettext("Not used: the network pays with its own key. Nothing is left of the credit.")

  defp credit_text(%{state: :own_key, without_key: :capped}),
    do:
      gettext(
        "Not used: the network pays with its own key. What is left is used, if the key is removed, once the monthly limit of the instance allows it."
      )

  # what cannot be read is not promised
  defp credit_text(%{state: :own_key, without_key: :unknown}),
    do: gettext("Not used: the network pays with its own key.")

  defp credit_text(%{state: :own_key}),
    do:
      gettext(
        "Not used: the network pays with its own key. What is left is used if the key is removed."
      )

  # ------------------------------------------------------------------ render

  @impl true
  def render(assigns) do
    assigns = assign(assigns, state: state(assigns.key, assigns.required?, assigns.credit))

    ~H"""
    <Layouts.net flash={@flash} active={:admin} {net_assigns(assigns)}>
      <p class="cj-label">
        <.link id="back" navigate={~p"/n/#{@network}/settings"}>{gettext("← Settings")}</.link>
      </p>
      <Cajetin.page_header
        title={gettext("AI")}
        intro={
          gettext(
            "The OpenRouter key that pays searching, writing and importing in this network. With its own, the network manages its AI spending."
          )
        }
      />

      <section class="cj-card" aria-labelledby="state-title">
        <div class="cj-pad cj-stack">
          <h2 id="state-title" class="font-bold">{gettext("Now")}</h2>
          <p id="ai-state">
            <span class={[
              "cj-mark px-2 py-0.5 text-xs",
              if(@state in [:own, :instance, :credit], do: "cj-ok", else: "cj-warn")
            ]}>
              {if @state in [:own, :instance, :credit], do: "✓", else: "!"} {state_text(@state)}
            </span>
          </p>
          <p :if={@key} id="ai-key" class="cj-small">
            {gettext("Key ending in %{last4}, saved on %{date}.",
              last4: @key.last4,
              date: Format.date(@key.saved_at)
            )}
          </p>
          <p :if={@required? and !@credit} id="ai-required" class="cj-small">
            {gettext(
              "The administrator of the instance asks this network to have its own key: without it, its AI does not work."
            )}
          </p>
          <div :if={@state == :failing} id="ai-failure">
            <Cajetin.notice kind={:error}>
              ! {stored_text(@key.failure)}
              {gettext("The AI of the network is stopped until it is fixed.")}
              <span :if={!@required? and !@credit}>
                {gettext("If you stop using the key, the instance pays again.")}
              </span>
              <span :if={@credit && @credit.without_key == :in_use}>
                {gettext("If you stop using the key, what is left of the credit pays again.")}
              </span>
            </Cajetin.notice>
          </div>
        </div>
      </section>

      <section :if={@credit} id="ai-credit" class="cj-card" aria-labelledby="credit-title">
        <div class="cj-pad cj-stack">
          <h2 id="credit-title" class="font-bold">{gettext("AI credit of the instance")}</h2>
          <dl class="cj-mail-facts">
            <div>
              <dt class="cj-label">{gettext("Credit")}</dt>
              <dd id="credit-granted">{AiCredit.amount(@credit.credit_usd)}</dd>
            </div>
            <div>
              <dt class="cj-label">{gettext("Used")}</dt>
              <dd id="credit-used">{AiCredit.amount(@credit.spent)}</dd>
            </div>
            <div>
              <dt class="cj-label">{gettext("Left")}</dt>
              <dd id="credit-left">{AiCredit.amount(@credit.left)}</dd>
            </div>
          </dl>
          <p id="credit-state">{credit_text(@credit)}</p>
        </div>
      </section>

      <Cajetin.notice :if={@info} id="ai-info" kind={:ok}>✓ {@info}</Cajetin.notice>
      <Cajetin.notice :if={@error} id="ai-error" kind={:error}>! {@error}</Cajetin.notice>

      <.form
        for={%{}}
        as={:ai}
        id="ai-form"
        phx-submit="save"
        autocomplete="off"
        style="display: flex; flex-direction: column; gap: 24px"
      >
        <section class="cj-card cj-pad" style="display: flex; flex-direction: column; gap: 16px">
          <h2 class="font-bold">{gettext("The key of this network")}</h2>
          <div class="cj-field">
            <label for={"ai_secret_#{@version}"}>
              {if @key, do: gettext("New OpenRouter key"), else: gettext("OpenRouter key")}
            </label>
            <input
              type="password"
              id={"ai_secret_#{@version}"}
              name="ai[secret_value]"
              autocomplete="new-password"
              placeholder="sk-or-v1-…"
              maxlength="512"
              required
              phx-update="ignore"
            />
            <span class="cj-label">
              {gettext("It is stored encrypted and is not shown again.")}
            </span>
          </div>
        </section>

        <div class="cj-stack cj-small">
          <p>
            {gettext("Before saving, the key is tested with a minimal call to each model.")}
          </p>
          <p>
            {gettext(
              "If the key stops working or runs out of credit, the AI of the network stops: the instance does not pay in its place."
            )}
          </p>
          <p>
            {gettext("To limit the spending, set a limit on the key in OpenRouter:")}
            <a href="https://openrouter.ai/settings/keys" target="_blank" rel="noopener noreferrer">
              openrouter.ai/settings/keys
            </a>
          </p>
        </div>
        <div class="cj-actions">
          <Cajetin.button id="test-and-save" type="submit" disabled={@testing or @read_only}>
            {if @testing, do: gettext("Testing…"), else: gettext("Test and save")}
          </Cajetin.button>
          <Cajetin.button
            :if={@key}
            id="stop-using"
            type="button"
            quiet
            phx-click="stop"
            data-confirm={stop_question(@required?, @credit)}
            disabled={@testing or @read_only}
          >
            {gettext("Stop using the key")}
          </Cajetin.button>
          <span :if={@read_only} class="cj-label">
            {gettext("The network is suspended: read only.")}
          </span>
        </div>
      </.form>
    </Layouts.net>
    """
  end

  # what pays, or does not, once the key is gone
  defp stop_question(_required?, %{without_key: :in_use}),
    do: gettext("The key is deleted and what is left of the AI credit pays the AI. Remove it?")

  defp stop_question(_required?, %{without_key: :spent}),
    do:
      gettext(
        "Nothing is left of the AI credit: without its own key the AI of this network stops. Remove it?"
      )

  defp stop_question(_required?, %{without_key: :capped}),
    do:
      gettext(
        "The monthly AI limit of the instance has been reached: without its own key the AI of this network stops. Remove it?"
      )

  defp stop_question(_required?, %{without_key: :unknown}),
    do:
      gettext(
        "The AI credit cannot be checked now: without its own key the AI works only if credit is left. Remove it?"
      )

  defp stop_question(true, nil),
    do: gettext("Without a key of its own the AI of this network stops working. Remove it?")

  defp stop_question(false, nil),
    do: gettext("The key is deleted and the instance pays the AI again. Remove it?")
end
