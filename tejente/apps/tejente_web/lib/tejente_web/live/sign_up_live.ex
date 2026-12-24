defmodule TejenteWeb.SignUpLive do
  @moduledoc """
  OR3, OR8: steps 3 and 4 of open registration, for a signed-in person with no network of their own: the name and
  the address, then the OpenRouter key. Nothing is stored until the key passes its test, and then everything at once
  (`OpenNetwork`). What was typed in step 3 travels in the address of step 4, so the language selector and the back
  button do not lose it; the key is not kept in the state of the page.
  """
  use TejenteWeb, :live_view

  alias Tejente.Networks.Networks.Application.OpenNetwork

  alias TejenteWeb.{
    AccountFields,
    Cajetin,
    NetworkAiKey,
    NetworkForm,
    Onboarding,
    OpenRegistration,
    Setup
  }

  alias TejenteWeb.Mail.TestLimit

  @tests_per_hour 10

  @impl true
  def mount(_params, session, socket) do
    if OpenRegistration.available?(socket.assigns.current_actor) do
      name = session["sign_up_name"]

      {:ok,
       assign(socket,
         page_title: gettext("Create your network"),
         email: Setup.email(socket.assigns.current_actor),
         address_prefix: Setup.address_prefix(),
         # who comes back in another session is asked for it again
         ask_name: name in [nil, ""],
         member_name: name || "",
         step: 3,
         form: NetworkForm.blank(),
         edited: false,
         errors: %{},
         error: nil,
         testing: false,
         version: 0
       )}
    else
      {:ok, away(socket, OpenNetwork.available(%{actor: socket.assigns.current_actor}))}
    end
  end

  # nothing to create, or not now: where the account lands, with the reason
  defp away(socket, answer) do
    reason =
      case answer do
        {:error, error} -> error
        :ok -> :account_not_eligible
      end

    socket
    |> then(
      &if(reason == :already_has_network,
        do: &1,
        else: put_flash(&1, :error, describe(reason))
      )
    )
    |> redirect(to: ~p"/networks")
  end

  @impl true
  def handle_params(%{"name" => name, "address" => address} = params, _uri, socket)
      when is_binary(name) and is_binary(address) do
    form = %{"name" => name, "address" => address}
    socket = assign(socket, form: form, edited: true, step: 3, errors: %{}, error: nil)

    if params["step"] == "key", do: {:noreply, to_key(socket)}, else: {:noreply, socket}
  end

  def handle_params(_params, _uri, socket), do: {:noreply, assign(socket, step: 3)}

  defp to_key(%{assigns: %{form: form, member_name: member}} = socket) do
    if AccountFields.name_error(member) do
      socket
    else
      case checked(socket, form["address"], form["name"]) do
        :ok -> assign(socket, step: 4)
        {:error, error} -> refused(socket, error)
      end
    end
  end

  defp checked(socket, id, name) do
    if NetworkForm.long_name?(name),
      do: {:error, {:invalid, nil, :name}},
      else: OpenNetwork.check(%{actor: socket.assigns.current_actor, id: id, name: name})
  end

  @impl true
  def handle_event("typed", %{"network" => typed} = params, socket) do
    {form, edited} =
      NetworkForm.typed(socket.assigns.form, socket.assigns.edited, typed, params["_target"])

    {:noreply,
     assign(socket,
       form: form,
       edited: edited,
       errors: %{},
       member_name: typed["member_name"] || socket.assigns.member_name
     )}
  end

  def handle_event(
        "continue",
        %{"network" => %{"name" => name, "address" => address} = sent},
        socket
      ) do
    {form, id, name} = NetworkForm.sent(name, address)
    member = String.trim(sent["member_name"] || socket.assigns.member_name)
    socket = assign(socket, form: form, member_name: member, error: nil)

    with nil <- AccountFields.name_error(member),
         :ok <- checked(socket, id, name) do
      {:noreply, push_patch(socket, to: step_path(name, id, "key"))}
    else
      {:error, error} -> {:noreply, refused(socket, error)}
      message -> {:noreply, assign(socket, errors: %{member_name: message})}
    end
  end

  def handle_event("create", _params, %{assigns: %{testing: true}} = socket),
    do: {:noreply, socket}

  def handle_event(
        "create",
        %{"ai" => %{"secret_value" => secret}},
        %{assigns: %{step: 4}} = socket
      ) do
    %{current_actor: actor, form: form, member_name: member} = socket.assigns
    actor_id = AccountFields.actor_id(member)
    id = form["address"]

    input = %{
      actor: actor,
      id: id,
      name: form["name"],
      actor_id: actor_id,
      member_name: member,
      test: &test(actor.id, id, actor_id, &1)
    }

    hidden = fn -> secret end

    {:noreply,
     socket
     |> assign(testing: true, error: nil)
     |> start_async(:create, fn -> create(input, hidden) end)}
  end

  # an event of the other step
  def handle_event(_event, _params, socket), do: {:noreply, socket}

  # nothing of what fails here may reach a crash report, which would carry the key
  defp create(input, secret) do
    OpenNetwork.run(Map.put(input, :secret, secret.()))
  rescue
    _ -> {:error, :failed}
  end

  # by person: the network does not exist, so its name would make as many counters as somebody wants
  defp test(user_id, network, actor_id, secret) do
    now = System.monotonic_time(:second)

    case TestLimit.take({:open_network, user_id}, now, @tests_per_hour) do
      :ok -> NetworkAiKey.check(network, actor_id, secret)
      {:error, seconds} -> {:error, {:limited, div(seconds + 59, 60)}}
    end
  end

  @impl true
  def handle_async(:create, {:ok, {:ok, %{id: id}}}, socket),
    do: {:noreply, push_navigate(socket, to: ~p"/sign-up/mail/#{id}")}

  def handle_async(:create, {:ok, {:error, error}}, socket),
    do: {:noreply, socket |> assign(testing: false) |> refused(error)}

  def handle_async(:create, {:exit, _}, socket),
    do: {:noreply, assign(socket, testing: false, error: describe(:failed))}

  # what belongs to a field of step 3 is said there
  defp refused(socket, {:already_exists, _, _} = error),
    do: assign(socket, step: 3, errors: NetworkForm.errors(error))

  defp refused(socket, {:invalid, _, field} = error) when field in [:id, :name],
    do: assign(socket, step: 3, errors: NetworkForm.errors(error))

  defp refused(socket, {:invalid, _, field}) when field in [:member_name, :actor_id],
    do:
      assign(socket,
        step: 3,
        ask_name: true,
        errors: %{member_name: AccountFields.name_error("")}
      )

  defp refused(socket, error), do: assign(socket, error: describe(error))

  defp step_path(name, address, nil),
    do: ~p"/sign-up/network?#{[name: name, address: address]}"

  defp step_path(name, address, step),
    do: ~p"/sign-up/network?#{[name: name, address: address, step: step]}"

  defp return_to(3, %{"name" => "", "address" => ""}), do: ~p"/sign-up/network"
  defp return_to(3, form), do: step_path(form["name"], form["address"], nil)
  defp return_to(4, form), do: step_path(form["name"], form["address"], "key")

  # ------------------------------------------------------------------ texts

  defp describe({:invalid, _, :secret}),
    do: gettext("That is not an OpenRouter key. Copy it whole, with no spaces inside.")

  defp describe({:test_failed, {:limited, minutes}}),
    do:
      ngettext(
        "Too many tests: at most 10 an hour. Wait %{count} minute.",
        "Too many tests: at most 10 an hour. Wait %{count} minutes.",
        minutes
      )

  defp describe({:test_failed, {step, reason}}),
    do: gettext("%{reason} Nothing has been created.", reason: NetworkAiKey.reason(step, reason))

  defp describe(:registration_closed), do: gettext("Registration is closed on this instance.")

  defp describe(:no_room),
    do: gettext("There is no room for more networks now. Try again another day.")

  defp describe(:already_has_network), do: gettext("You already have a network of your own.")

  defp describe(:account_not_eligible),
    do: gettext("This account cannot have a network of its own.")

  defp describe(_other),
    do: gettext("It could not be created. Nothing has been saved: try again.")

  # ------------------------------------------------------------------ render

  @impl true
  def render(assigns) do
    ~H"""
    <Onboarding.sign_up_shell
      flash={@flash}
      step={@step}
      email={@email}
      return_to={return_to(@step, @form)}
    >
      <.network :if={@step == 3} {assigns} />
      <.key :if={@step == 4} {assigns} />
    </Onboarding.sign_up_shell>
    """
  end

  defp network(assigns) do
    ~H"""
    <div>
      <h1 class="cj-page-title">{gettext("Create your network")}</h1>
      <p class="cj-page-intro">
        {gettext("A network gathers what a team or a company knows. You administer it.")}
      </p>
    </div>
    <Cajetin.notice :if={@error} id="sign-up-error" kind={:error}>! {@error}</Cajetin.notice>
    <form
      id="sign-up-network"
      class="cj-onboarding-form"
      phx-change="typed"
      phx-submit="continue"
      novalidate
    >
      <Cajetin.field
        :if={@ask_name}
        id="member-name"
        name="network[member_name]"
        label={gettext("Your name")}
        value={@member_name}
        error={@errors[:member_name]}
        autocomplete="name"
        maxlength="60"
        required
      />
      <Onboarding.network_fields form={@form} errors={@errors} address_prefix={@address_prefix} />
      <div class="cj-actions">
        <Cajetin.button type="submit">{gettext("Continue")}</Cajetin.button>
      </div>
    </form>
    """
  end

  # `phx-no-format` in the guide: a space added around a link would be shown before the full stop
  defp key(assigns) do
    ~H"""
    <div>
      <h1 class="cj-page-title">{gettext("Connect the AI of your network")}</h1>
      <p class="cj-page-intro">
        {gettext(
          "Tejente uses OpenRouter to search and to read documents. The spending goes to your account, not to ours."
        )}
      </p>
    </div>
    <ol id="openrouter-guide" class="cj-guide" phx-no-format>
      <li><Cajetin.sentence text={gettext("Create an account in %{link}.", link: "%{link}")}><:part name="link"><.external href="https://openrouter.ai">openrouter.ai</.external></:part></Cajetin.sentence></li>
      <li><Cajetin.sentence text={gettext("Add credit in %{link}. A few dollars are enough to try.", link: "%{link}")}><:part name="link"><.external href="https://openrouter.ai/settings/credits">Credits</.external></:part></Cajetin.sentence></li>
      <li><Cajetin.sentence text={gettext("Create a key in %{link} and set a spending limit on it.", link: "%{link}")}><:part name="link"><.external href="https://openrouter.ai/settings/keys">openrouter.ai/settings/keys</.external></:part></Cajetin.sentence></li>
      <li>{gettext("Paste it here: we test it before creating the network.")}</li>
    </ol>
    <.form
      for={%{}}
      as={:ai}
      id="sign-up-key"
      class="cj-onboarding-form"
      phx-submit="create"
      autocomplete="off"
    >
      <div class="cj-field">
        <label for="ai_secret">{gettext("OpenRouter key")}</label>
        <input
          type="password"
          id="ai_secret"
          name="ai[secret_value]"
          autocomplete="new-password"
          placeholder="sk-or-v1-…"
          maxlength="512"
          aria-describedby="ai_secret_hint"
          required
          phx-update="ignore"
        />
        <p id="ai_secret_hint" class="cj-hint cj-muted">
          {gettext(
            "It is stored encrypted and is not shown again. You can change it in Settings > AI."
          )}
        </p>
      </div>
      <Cajetin.notice :if={@error} id="sign-up-error" kind={:error}>! {@error}</Cajetin.notice>
      <div class="cj-actions">
        <Cajetin.button id="create-network" type="submit" disabled={@testing}>
          {if @testing, do: gettext("Testing…"), else: gettext("Test the key and create the network")}
        </Cajetin.button>
        <Cajetin.button
          :if={!@testing}
          id="sign-up-back"
          quiet
          patch={step_path(@form["name"], @form["address"], nil)}
        >
          {gettext("Back")}
        </Cajetin.button>
      </div>
    </.form>
    """
  end

  attr :href, :string, required: true
  slot :inner_block, required: true

  defp external(assigns),
    do:
      ~H|<a href={@href} target="_blank" rel="noopener noreferrer">{render_slot(@inner_block)}</a>|
end
