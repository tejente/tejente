defmodule TejenteWeb.AccountsAdminHTML do
  @moduledoc """
  What the two screens of the accounts of a network share (AUTH14, AUTH15): the frame, which is the
  network's when an admin of the network comes and the instance's when the instance admin does, and the
  block that hands over a temporary password.
  """
  use TejenteWeb, :html

  alias TejenteWeb.Cajetin

  @doc "The network's layout inside a network, the instance's outside."
  attr :flash, :map, required: true
  attr :assigns, :map, required: true
  attr :instance, :boolean, required: true
  slot :inner_block, required: true

  def shell(assigns) do
    ~H"""
    <Layouts.access :if={@instance} flash={@flash} current_actor={@assigns.current_actor}>
      {render_slot(@inner_block)}
    </Layouts.access>
    <Layouts.net
      :if={!@instance}
      flash={@flash}
      active={:admin}
      {TejenteWeb.NetScope.net_assigns(@assigns)}
    >
      {render_slot(@inner_block)}
    </Layouts.net>
    """
  end

  @doc "The message to hand to the person, with the password inside, shown once."
  attr :message, :string, required: true
  attr :password, :string, required: true

  def handover(assigns) do
    ~H"""
    <p class="font-bold">{gettext("Hand these details over through a private channel")}</p>
    <div class="cj-code">
      <pre id="handover">{@message}</pre>
      <Cajetin.button type="button" phx-click={JS.dispatch("tejente:copy", to: "#handover")}>
        {gettext("Copy")}
      </Cajetin.button>
    </div>
    <p class="sr-only">
      {gettext("The temporary password is")} <span id="temporary-password">{@password}</span>
    </p>
    <Cajetin.notice kind={:warn}>
      ! {gettext("The temporary password will not be shown again. If it is lost, reset it again.")}
    </Cajetin.notice>
    """
  end

  @doc "The text a person is given to enter for the first time."
  def message(email, password) do
    gettext(
      "Sign in at %{url}\nE-mail: %{email}\nTemporary password: %{password}\nWhen you sign in you will be asked to choose your own.",
      url: TejenteWeb.Endpoint.url(),
      email: email,
      password: password
    )
  end
end
