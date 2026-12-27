defmodule TejenteWeb.SignUpMailLive do
  @moduledoc """
  OR9: the last step of open registration (the fifth, or the fourth for a network born with credit), optional: the mail of the network just created, with the form, the test and the
  errors of `NetworkMailLive` (ML6). «Not now» goes on to the welcome, and the network sends by the mail of the
  instance.
  """
  use TejenteWeb, :live_view

  alias Tejente.Networks.Memberships.Application.ListMyNetworks
  alias Tejente.Networks.Settings.Application.{GetNetworkAiKey, GetNetworkMail}
  alias TejenteWeb.{Cajetin, NetworkMailForm, Onboarding, Setup}

  @impl true
  def mount(%{"network" => id}, _session, socket) do
    actor = socket.assigns.current_actor
    {:ok, mine} = ListMyNetworks.run(actor.id)

    # with a mail already, there is nothing to offer
    with %{name: name} <- Enum.find(mine, &(&1.id == id)),
         {:ok, nil} <- GetNetworkMail.run(%{actor: actor, network: id}),
         # how it was born, whatever the instance says now
         {:ok, %{credit?: credit}} <- GetNetworkAiKey.run(%{actor: actor, network: id}) do
      {:ok,
       assign(socket,
         page_title: gettext("The mail of your network"),
         network: id,
         network_name: name,
         credit: credit,
         email: Setup.email(actor),
         form: NetworkMailForm.blank("resend"),
         sending: false,
         error: nil
       )}
    else
      _ -> {:ok, redirect(socket, to: ~p"/networks")}
    end
  end

  @impl true
  def handle_event("change", %{"mail" => params}, socket),
    do: {:noreply, assign(socket, form: NetworkMailForm.written(socket.assigns.form, params))}

  def handle_event("save", _params, %{assigns: %{sending: true}} = socket), do: {:noreply, socket}

  def handle_event("save", %{"mail" => params}, socket) do
    %{current_actor: actor, network: network, network_name: name, email: email} = socket.assigns
    form = NetworkMailForm.written(socket.assigns.form, params)
    to = %{actor: actor, network: network, network_name: name, recipient: email}
    socket = assign(socket, form: form, error: nil)

    case NetworkMailForm.saving(to, form, params["secret_value"]) do
      {:ok, save} -> {:noreply, socket |> assign(sending: true) |> start_async(:save, save)}
      {:error, message} -> {:noreply, assign(socket, error: message)}
    end
  end

  @impl true
  def handle_async(:save, {:ok, :ok}, socket) do
    {:noreply,
     socket
     |> put_flash(:info, gettext("The server accepted the test mail: saved. Look at your inbox."))
     |> push_navigate(to: ~p"/n/#{socket.assigns.network}/welcome")}
  end

  def handle_async(:save, {:ok, {:error, error}}, socket), do: {:noreply, failed(socket, error)}
  def handle_async(:save, {:exit, _}, socket), do: {:noreply, failed(socket, :failed)}

  defp failed(socket, error),
    do:
      assign(socket,
        sending: false,
        error: NetworkMailForm.describe(error, socket.assigns.form)
      )

  @impl true
  def render(assigns) do
    ~H"""
    <Onboarding.sign_up_shell
      flash={@flash}
      step={if @credit, do: 4, else: 5}
      credit={@credit}
      email={@email}
      network={@network_name}
      return_to={~p"/sign-up/mail/#{@network}"}
    >
      <div>
        <h1 class="cj-page-title">{gettext("Should your network send with your own mail?")}</h1>
        <p class="cj-page-intro">
          {gettext(
            "Your network is created. The invitations to your team will carry your sender. If you leave it for later, they go out by the mail of this instance."
          )}
        </p>
      </div>
      <.form
        for={%{}}
        as={:mail}
        id="mail-form"
        class="cj-onboarding-form"
        phx-change="change"
        phx-submit="save"
        autocomplete="off"
      >
        <NetworkMailForm.fields form={@form} />
        <p class="cj-small">
          {gettext("The test is sent to the address of your account, %{email}.", email: @email)}
          {gettext("It is saved only if the server accepts it.")}
        </p>
        <Cajetin.notice :if={@error} id="mail-error" kind={:error}>! {@error}</Cajetin.notice>
        <div class="cj-actions">
          <Cajetin.button id="test-and-save" type="submit" disabled={@sending}>
            {if @sending, do: gettext("Sending…"), else: gettext("Test and save")}
          </Cajetin.button>
          <Cajetin.button id="not-now" quiet navigate={~p"/n/#{@network}/welcome"}>
            {gettext("Not now")}
          </Cajetin.button>
        </div>
      </.form>
    </Onboarding.sign_up_shell>
    """
  end
end
