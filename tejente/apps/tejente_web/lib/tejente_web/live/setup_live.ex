defmodule TejenteWeb.SetupLive do
  @moduledoc """
  The onboarding of the instance (ON3, ON5–ON7, ON10–ON14). Which step is shown comes from `Setup.state/1`:
  while there is no network, the system check and then the name and address of the first one; once it exists
  and nobody is in it, who will administer it. The checks run when the page opens and on "Check again", off
  the LiveView. Step 2 is reached only after they pass on this page; `?step=network` (the language selector
  returns there) asks to go on to it by itself.
  """
  use TejenteWeb, :live_view

  alias Tejente.Networks.Networks.Application.CreateNetwork
  alias TejenteWeb.{Cajetin, Mail, Onboarding, Setup}
  alias TejenteWeb.Setup.{CheckReport, Checks}

  @max_name 100

  @impl true
  def mount(params, _session, socket) do
    actor = socket.assigns.current_actor

    case Setup.state(actor) do
      :no_network ->
        socket =
          socket
          |> assign(email: Setup.email(actor), results: nil, resume: params["step"] == "network")
          |> assign(address_prefix: Setup.address_prefix())
          |> assign(network_form: %{"name" => "", "address" => ""}, edited: false, errors: %{})
          |> show(:checks)

        {:ok, if(connected?(socket), do: check(socket), else: assign(socket, checking: true))}

      {:needs_admin, network} ->
        {:ok, socket |> assign(email: Setup.email(actor), network: network) |> show(:admin)}

      :done ->
        {:ok, push_navigate(socket, to: ~p"/admin")}
    end
  end

  @impl true
  def handle_event("recheck", _params, %{assigns: %{step: :checks}} = socket) do
    cond do
      socket.assigns.checking -> {:noreply, socket}
      still_empty?(socket) -> {:noreply, check(socket)}
      true -> {:noreply, push_navigate(socket, to: ~p"/setup")}
    end
  end

  def handle_event("continue", _params, %{assigns: %{step: :checks}} = socket) do
    cond do
      socket.assigns.checking or not Checks.passed?(socket.assigns.results) -> {:noreply, socket}
      still_empty?(socket) -> {:noreply, show(socket, :network)}
      true -> {:noreply, push_navigate(socket, to: ~p"/setup")}
    end
  end

  def handle_event("back", _params, %{assigns: %{step: :network}} = socket),
    do: {:noreply, show(socket, :checks)}

  def handle_event(
        "change_network",
        %{"network" => typed} = params,
        %{assigns: %{step: :network}} = socket
      ) do
    form = Map.merge(socket.assigns.network_form, Map.take(typed, ["name", "address"]))

    # the address follows the name until somebody writes in it; emptied, it follows again
    edited =
      case params["_target"] do
        ["network", "address"] -> form["address"] != ""
        _ -> socket.assigns.edited
      end

    form =
      if edited or params["_target"] == ["network", "address"],
        do: form,
        else: %{form | "address" => Setup.slug(form["name"])}

    {:noreply, assign(socket, network_form: form, edited: edited, errors: %{})}
  end

  def handle_event(
        "create_network",
        %{"network" => %{"name" => name, "address" => address}},
        %{assigns: %{step: :network}} = socket
      ) do
    form = %{"name" => name, "address" => address}
    name = String.trim(name)

    address =
      case String.trim(address) do
        "" -> Setup.slug(name)
        typed -> typed
      end

    socket = assign(socket, network_form: %{form | "address" => address})

    if String.length(name) > @max_name,
      do: {:noreply, assign(socket, errors: %{name: name_error()})},
      else: {:noreply, create(socket, address, name)}
  end

  # an event of another step, or one that was not offered
  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp create(socket, id, name) do
    input = %{actor: socket.assigns.current_actor, id: id, name: name, first: true}

    case CreateNetwork.run(input) do
      {:ok, network} ->
        socket |> assign(network: %{id: network.id, name: network.name}) |> show(:admin)

      # somebody else set it up meanwhile: the state says what comes next
      {:error, :not_first_network} ->
        push_navigate(socket, to: ~p"/setup")

      {:error, {:already_exists, _, _}} ->
        assign(socket,
          errors: %{
            address:
              gettext(
                "That address is already taken. A deleted network keeps its address too. Choose another one."
              )
          }
        )

      {:error, {:invalid, _, :name}} ->
        assign(socket, errors: %{name: name_error()})

      {:error, {:invalid, _, :id}} ->
        assign(socket,
          errors: %{
            address:
              gettext(
                "Write up to 63 lower case letters, numbers and hyphens, starting with a letter or a number."
              )
          }
        )
    end
  end

  defp name_error, do: gettext("Write a name of up to %{count} characters.", count: @max_name)

  defp still_empty?(socket), do: Setup.state(socket.assigns.current_actor) == :no_network

  defp show(socket, step), do: assign(socket, step: step, page_title: title(step))

  defp title(:checks), do: gettext("Check the system")
  defp title(:network), do: gettext("Create the first network")
  defp title(:admin), do: gettext("Name its administrator")

  @impl true
  def handle_async(:checks, {:ok, results}, socket) do
    socket = assign(socket, results: results, checking: false)

    if socket.assigns.resume and socket.assigns.step == :checks and Checks.passed?(results),
      do: {:noreply, socket |> assign(resume: false) |> show(:network)},
      else: {:noreply, assign(socket, resume: false)}
  end

  def handle_async(:checks, {:exit, _reason}, socket),
    do: {:noreply, assign(socket, results: :failed, checking: false)}

  defp check(socket) do
    # read here: the check runs in another process, which knows neither
    asker = %{email: socket.assigns.email, locale: Gettext.get_locale(TejenteWeb.Gettext)}

    socket
    |> assign(results: nil, checking: true)
    |> start_async(:checks, fn -> Checks.run(asker) end)
  end

  @impl true
  def render(%{step: :admin} = assigns) do
    ~H"""
    <Onboarding.shell flash={@flash} step={3} email={@email} return_to={~p"/setup"}>
      <Onboarding.administrator network={@network} confirm_email={Mail.enabled?()} />
    </Onboarding.shell>
    """
  end

  def render(%{step: :network} = assigns) do
    ~H"""
    <Onboarding.shell flash={@flash} step={2} email={@email} return_to={~p"/setup?step=network"}>
      <div>
        <h1 class="cj-page-title">{gettext("Create your first network")}</h1>
        <p class="cj-page-intro">
          {gettext("A network gathers what a team or a company knows. You can create more later.")}
        </p>
      </div>
      <form
        id="setup-network"
        class="cj-onboarding-form"
        phx-change="change_network"
        phx-submit="create_network"
      >
        <Cajetin.field
          id="network-name"
          name="network[name]"
          label={gettext("Network name")}
          value={@network_form["name"]}
          error={@errors[:name]}
          autocomplete="off"
          maxlength="100"
          required
        />
        <div class="cj-field">
          <label for="network-address">{gettext("Address")}</label>
          <div class="cj-address">
            <span class="cj-address-prefix" id="network-address-prefix">{@address_prefix}</span>
            <input
              id="network-address"
              name="network[address]"
              type="text"
              value={@network_form["address"]}
              maxlength="63"
              autocomplete="off"
              autocapitalize="off"
              spellcheck="false"
              aria-invalid={@errors[:address] && "true"}
              aria-describedby={
                if @errors[:address],
                  do: "network-address-error network-address-hint",
                  else: "network-address-hint"
              }
            />
          </div>
          <div
            :if={@errors[:address]}
            id="network-address-error"
            class="cj-notice cj-error"
            role="alert"
          >
            ! {@errors[:address]}
          </div>
          <p id="network-address-hint" class="cj-small">
            {gettext("It comes from the name. The name can be changed later; the address cannot.")}
          </p>
        </div>
        <div class="cj-actions">
          <Cajetin.button type="submit">{gettext("Create network")}</Cajetin.button>
          <Cajetin.button id="setup-back" type="button" quiet phx-click="back">
            {gettext("Back")}
          </Cajetin.button>
        </div>
      </form>
    </Onboarding.shell>
    """
  end

  def render(assigns) do
    assigns = assign(assigns, :blocking, CheckReport.blocking(assigns.results))

    ~H"""
    <Onboarding.shell flash={@flash} step={1} email={@email} return_to={~p"/setup"}>
      <CheckReport.report results={@results} checking={@checking} />
      <div class="cj-actions">
        <%= if @blocking > 0 do %>
          <.recheck checking={@checking} />
          <.continue disabled />
          <span class="cj-small cj-muted">
            {gettext("It is enabled when no error is left.")}
          </span>
        <% else %>
          <.continue disabled={@checking or not Checks.passed?(@results)} />
          <.recheck checking={@checking} quiet />
        <% end %>
      </div>
    </Onboarding.shell>
    """
  end

  attr :disabled, :boolean, default: false

  defp continue(assigns) do
    ~H"""
    <Cajetin.button id="setup-continue" type="button" phx-click="continue" disabled={@disabled}>
      {gettext("Continue")}
    </Cajetin.button>
    """
  end

  attr :checking, :boolean, required: true
  attr :quiet, :boolean, default: false

  defp recheck(assigns) do
    ~H"""
    <Cajetin.button
      id="setup-recheck"
      type="button"
      quiet={@quiet}
      phx-click="recheck"
      disabled={@checking}
    >
      {gettext("Check again")}
    </Cajetin.button>
    """
  end
end
