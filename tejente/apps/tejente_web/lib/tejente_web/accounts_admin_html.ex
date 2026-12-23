defmodule TejenteWeb.AccountsAdminHTML do
  @moduledoc """
  What the two screens of the accounts of a network share (AUTH14, AUTH15): the block that hands over a
  temporary password.
  """
  use TejenteWeb, :html

  alias TejenteWeb.Cajetin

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
