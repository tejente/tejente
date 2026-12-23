defmodule TejenteWeb.AccountNewLive do
  @moduledoc """
  AUTH14 (mock-up `AltaUsuario`): an admin gives a person an account with a temporary password. It serves
  the admin of a network (`/n/:network/members/new-account`) and the instance admin
  (`/admin/networks/:network/accounts/new`, how a network gets its first admin without mail). The password
  is made by `accounts`, shown once on this screen and kept nowhere else: leaving the screen, or asking for
  another person, drops it. An e-mail that already has an account only joins the network.
  """
  use TejenteWeb, :live_view

  alias TejenteWeb.{AccountsAdmin, AccountsAdminHTML, Cajetin}

  @blank %{"email" => "", "actor_id" => "", "roles" => "", "admin" => "false"}

  @impl true
  def mount(%{"network" => network}, _session, socket) do
    {:ok,
     assign(socket,
       page_title: gettext("Create an account for a person"),
       network: network,
       instance: !Map.has_key?(socket.assigns, :member),
       form: @blank,
       errors: %{},
       error: nil,
       result: nil
     )}
  end

  @impl true
  def handle_info(_message, socket), do: {:noreply, socket}

  @impl true
  def handle_event("create", %{"account" => f}, socket) do
    if Map.get(socket.assigns, :read_only, false) do
      {:noreply,
       assign(socket, error: gettext("The network is suspended: accounts cannot be created."))}
    else
      fields = %{
        email: String.trim(f["email"] || ""),
        actor_id: String.trim(f["actor_id"] || ""),
        kind: :person,
        roles: roles(f["roles"]),
        admin: f["admin"] == "true"
      }

      create(assign(socket, form: f, errors: %{}, error: nil), fields)
    end
  end

  def handle_event("another", _params, socket),
    do: {:noreply, assign(socket, result: nil, form: @blank, errors: %{}, error: nil)}

  defp create(socket, fields) do
    case AccountsAdmin.create(socket.assigns.current_actor, socket.assigns.network, fields) do
      {:ok, %{outcome: outcome} = account} ->
        {:noreply,
         assign(socket,
           result: %{
             outcome: outcome,
             email: fields.email,
             actor_id: fields.actor_id,
             password: account.temporary_password,
             message: message(account, fields)
           },
           form: @blank
         )}

      {:error, error} ->
        {:noreply, fail(socket, error)}
    end
  end

  defp message(%{temporary_password: nil}, _fields), do: nil
  defp message(%{temporary_password: pw}, fields), do: AccountsAdminHTML.message(fields.email, pw)

  defp roles(text),
    do:
      (text || "")
      |> String.split(",", trim: true)
      |> Enum.map(&String.trim/1)
      |> Enum.reject(&(&1 == ""))

  defp fail(socket, :actor_taken),
    do:
      field(
        socket,
        "actor_id",
        gettext("Another member or an open invitation already has that name.")
      )

  defp fail(socket, :actor_reserved),
    do:
      field(
        socket,
        "actor_id",
        gettext("That name belonged to someone who left and is not reused.")
      )

  defp fail(socket, {:invalid, _, :email}),
    do: field(socket, "email", dgettext("errors", "The e-mail is not valid."))

  defp fail(socket, {:invalid, Tejente.Accounts.Users.Domain.Email, _}),
    do: field(socket, "email", dgettext("errors", "The e-mail is not valid."))

  defp fail(socket, {:invalid, _, :actor_id}),
    do:
      field(
        socket,
        "actor_id",
        gettext("Use lowercase letters, numbers and hyphens, without spaces.")
      )

  defp fail(socket, {:invalid, _, :roles}),
    do:
      field(
        socket,
        "roles",
        gettext("Each role starts with “role:” and continues in lowercase, separated by commas.")
      )

  defp fail(socket, {:role_not_in_catalog, _} = error),
    do: field(socket, "roles", TejenteWeb.RoleErrors.describe(error))

  # AUTH21: a network admin does not learn why
  defp fail(%{assigns: %{instance: false}} = socket, :account_not_eligible),
    do: assign(socket, error: gettext("This account cannot be a member of the network."))

  defp fail(socket, :account_not_eligible),
    do:
      assign(socket,
        error:
          gettext(
            "That account has a role on the platform, so it cannot be a member of a network. Whoever needs both uses two accounts."
          )
      )

  defp fail(socket, {:email_taken, _}),
    do: assign(socket, error: gettext("That e-mail has just been registered: try again."))

  defp fail(socket, {:forbidden, _}),
    do:
      assign(socket, error: dgettext("errors", "You are not allowed to administer this network."))

  defp fail(socket, _other),
    do: assign(socket, error: gettext("The account could not be created."))

  defp field(socket, name, message), do: assign(socket, errors: %{name => message})

  @impl true
  def render(assigns) do
    ~H"""
    <AccountsAdminHTML.shell flash={@flash} assigns={assigns} instance={@instance}>
      <.link navigate={back(@instance, @network)}>{gettext("← Administer · Members")}</.link>
      <Cajetin.page_header
        title={gettext("Create an account for a person")}
        intro={
          gettext(
            "Without e-mail: you give them a temporary password and they change it when they first sign in."
          )
        }
      />
      <Cajetin.notice :if={@error} kind={:error}>! {@error}</Cajetin.notice>
      <Cajetin.notice :if={Map.get(assigns, :read_only, false)} kind={:warn}>
        ○ {gettext("The network is suspended: accounts cannot be created.")}
      </Cajetin.notice>

      <.form
        :if={!@result}
        for={%{}}
        as={:account}
        id="account-form"
        phx-submit="create"
        class="cj-card cj-pad cj-stack"
      >
        <Cajetin.field
          id="account_email"
          name="account[email]"
          type="email"
          label={gettext("E-mail")}
          value={@form["email"]}
          error={@errors["email"]}
          autocomplete="off"
          required
        />
        <p class="cj-hint">{gettext("They will sign in with it. We send them nothing.")}</p>
        <Cajetin.field
          id="account_actor_id"
          name="account[actor_id]"
          label={gettext("Name in the network")}
          value={@form["actor_id"]}
          error={@errors["actor_id"]}
          autocomplete="off"
          required
        />
        <p class="cj-hint">
          {gettext("This is how others and their agents will see them. It does not change later.")}
        </p>
        <Cajetin.field
          id="account_roles"
          name="account[roles]"
          label={gettext("Roles (separated by commas, optional)")}
          value={@form["roles"]}
          error={@errors["roles"]}
          placeholder="role:sales, role:finance"
          autocomplete="off"
        />
        <label class="cj-choice">
          <input type="hidden" name="account[admin]" value="false" />
          <input
            type="checkbox"
            name="account[admin]"
            value="true"
            checked={@form["admin"] == "true"}
          /> {gettext("Administers the network")}
        </label>
        <p class="cj-hint">
          {gettext(
            "The temporary password is generated at random. It only works to sign in once: afterwards they will have to choose their own."
          )}
        </p>
        <div class="cj-row">
          <Cajetin.button type="submit" disabled={Map.get(assigns, :read_only, false)}>
            {gettext("Register the account")}
          </Cajetin.button>
          <.link navigate={back(@instance, @network)}>{gettext("Cancel")}</.link>
        </div>
      </.form>

      <section :if={@result} id="result" class="cj-card cj-pad cj-stack">
        <Cajetin.notice :if={@result.outcome == :created} kind={:ok}>
          ✓ {gettext("Account created: %{name} is now a member of the network.",
            name: @result.actor_id
          )}
        </Cajetin.notice>
        <Cajetin.notice :if={@result.outcome == :joined} kind={:ok}>
          ✓ {gettext(
            "%{name} already had an account with %{email}: they have joined the network. Their password was not touched.",
            name: @result.actor_id,
            email: @result.email
          )}
        </Cajetin.notice>
        <AccountsAdminHTML.handover
          :if={@result.outcome == :created}
          message={@result.message}
          password={@result.password}
        />
        <div class="cj-row">
          <Cajetin.button id="another" type="button" phx-click="another">
            {gettext("Create another account")}
          </Cajetin.button>
          <.link navigate={back(@instance, @network)}>{gettext("Back to Members")}</.link>
        </div>
      </section>
    </AccountsAdminHTML.shell>
    """
  end

  defp back(true, _network), do: "/admin/networks"
  defp back(false, network), do: "/n/#{network}/admin?tab=members"
end
