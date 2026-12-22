defmodule TejenteWeb.SetupLive do
  @moduledoc """
  Step 1 of the onboarding of the instance (ON3, ON5–ON7): the system check. The checks run when the page
  opens and on "Check again", off the LiveView, so the page shows "checking" meanwhile. "Continue" is refused
  here too while something blocks or the checks have not ended. It only answers while the installation has
  never had a network.
  """
  use TejenteWeb, :live_view

  alias Tejente.Accounts.Users.Application.FindEmails
  alias Tejente.Shared.Actor
  alias TejenteWeb.{Cajetin, Onboarding, Setup}
  alias TejenteWeb.Setup.Checks

  @impl true
  def mount(_params, _session, socket) do
    actor = socket.assigns.current_actor

    if Setup.pending?(actor) do
      socket =
        assign(socket, page_title: gettext("Check the system"), email: email(actor), results: nil)

      {:ok, if(connected?(socket), do: check(socket), else: assign(socket, checking: true))}
    else
      {:ok, push_navigate(socket, to: ~p"/admin/networks")}
    end
  end

  @impl true
  def handle_event("recheck", _params, socket) do
    cond do
      socket.assigns.checking -> {:noreply, socket}
      Setup.pending?(socket.assigns.current_actor) -> {:noreply, check(socket)}
      true -> {:noreply, push_navigate(socket, to: ~p"/admin/networks")}
    end
  end

  def handle_event("continue", _params, socket) do
    if not socket.assigns.checking and Checks.passed?(socket.assigns.results),
      do: {:noreply, push_navigate(socket, to: ~p"/admin/networks")},
      else: {:noreply, socket}
  end

  @impl true
  def handle_async(:checks, {:ok, results}, socket),
    do: {:noreply, assign(socket, results: results, checking: false)}

  def handle_async(:checks, {:exit, _reason}, socket),
    do: {:noreply, assign(socket, results: :failed, checking: false)}

  defp check(socket),
    do:
      socket
      |> assign(results: nil, checking: true)
      |> start_async(:checks, &Checks.run/0)

  defp email(actor) do
    id = Actor.principal_id(actor)
    {:ok, emails} = FindEmails.run(%{actor: Actor.system(), user_ids: [id]})
    Map.get(emails, id)
  end

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :blocking, blocking(assigns.results))

    ~H"""
    <Onboarding.shell flash={@flash} step={1} email={@email} return_to={~p"/setup"}>
      <div role="status">
        <h1 class="cj-page-title">{title(@checking, @results, @blocking)}</h1>
        <p class="cj-page-intro">{intro(@checking, @results, @blocking)}</p>
      </div>
      <ul class="cj-checks" aria-label={gettext("System checks")}>
        <Onboarding.check_row
          :for={row <- rows(@results)}
          id={"check-#{row.id}"}
          name={name(row.id)}
          status={row.status}
          commands={commands(row)}
        >
          {sentence(row)}
        </Onboarding.check_row>
      </ul>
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

  defp rows(results) when is_list(results), do: results
  defp rows(nil), do: Enum.map(Checks.ids(), &%{id: &1, status: :checking, reason: :checking})
  defp rows(:failed), do: []

  defp blocking(results) when is_list(results),
    do: Enum.count(results, &(&1.status == :blocked))

  defp blocking(_), do: 0

  defp title(true, _, _), do: gettext("Checking the system")
  defp title(_, :failed, _), do: gettext("The system could not be checked")
  defp title(_, _, 0), do: gettext("All set to start")

  defp title(_, _, 1), do: gettext("One thing to fix")
  defp title(_, _, count), do: gettext("%{count} things to fix", count: count)

  defp intro(true, _, _), do: gettext("This takes a few seconds.")
  defp intro(_, :failed, _), do: gettext("Check again.")

  defp intro(_, _, 0),
    do: gettext("We have tried what Tejente needs to work. A warning does not stop you.")

  defp intro(_, _, _),
    do: gettext("Correct it on the server and check again. You will not lose anything.")

  defp name(:database), do: gettext("Database")
  defp name(:vault), do: gettext("Document store")
  defp name(:ai), do: gettext("Artificial intelligence")
  defp name(:mail), do: gettext("Mail")
  defp name(:url), do: gettext("Public address")

  # the commands of `tejente` that change the settings a failure names
  defp commands(row), do: Enum.map(Map.get(row, :variables, []), &("tejente config set " <> &1))

  defp sentence(%{status: :checking}), do: gettext("Checking…")

  defp sentence(%{id: :database, status: :ok}), do: gettext("Connected and up to date.")

  defp sentence(%{id: :database, reason: :pending_migrations}),
    do:
      gettext(
        "The database is not up to date. Restart Tejente; if it stays so, check DATABASE_URL:"
      )

  defp sentence(%{id: :database}),
    do:
      gettext(
        "Tejente cannot use the database. Check DATABASE_URL on the server and restart Tejente:"
      )

  defp sentence(%{id: :vault, status: :ok}), do: gettext("It stores and returns encrypted files.")

  defp sentence(%{id: :vault, reason: reason, variables: variables}) do
    what =
      case reason do
        :write_failed -> gettext("Tejente cannot save files.")
        :read_failed -> gettext("Tejente cannot read back what it saves.")
        :mismatch -> gettext("What Tejente reads back is not what it saved.")
        :remove_failed -> gettext("Tejente cannot remove files.")
      end

    what <>
      " " <>
      gettext("Check %{variables} on the server and restart Tejente:",
        variables: Enum.join(variables, ", ")
      )
  end

  defp sentence(%{id: :ai, reason: :ok}), do: gettext("OpenRouter answers with your key.")

  defp sentence(%{id: :ai, reason: :disabled}),
    do: gettext("This installation uses local models: there is no external service to check.")

  defp sentence(%{id: :ai, reason: :rejected_key}),
    do:
      gettext(
        "OpenRouter rejects the key (OPENROUTER_API_KEY). Change it on the server and restart Tejente:"
      )

  defp sentence(%{id: :ai, reason: :no_credit}),
    do:
      gettext(
        "The OpenRouter account has no credit. Add credit, or set another OPENROUTER_API_KEY and restart Tejente:"
      )

  defp sentence(%{id: :ai, reason: :unknown_model, dimensions: size}),
    do:
      gettext(
        "OpenRouter does not serve the model of TEJENTE_EMBEDDING_MODEL. Put in TEJENTE_EMBEDDING_MODEL, in the server's configuration, a model of %{size} dimensions and restart Tejente.",
        size: size
      )

  defp sentence(%{id: :ai, reason: :unknown_model}),
    do:
      gettext(
        "OpenRouter does not serve the model of TEJENTE_LLM_MODEL. Change it on the server and restart Tejente:"
      )

  defp sentence(%{id: :ai, reason: :wrong_dimensions, dimensions: size}),
    do:
      gettext(
        "The embedding model does not give vectors of %{size} dimensions, the size of this installation (TEJENTE_EMBEDDING_DIMENSIONS). Put in TEJENTE_EMBEDDING_MODEL, in the server's configuration, a model of %{size} dimensions and restart Tejente.",
        size: size
      )

  defp sentence(%{id: :ai, reason: :timeout}),
    do: gettext("OpenRouter took too long to answer. You can continue and check again later.")

  defp sentence(%{id: :ai, reason: :rate_limited}),
    do:
      gettext("OpenRouter is limiting the requests now. You can continue and check again later.")

  defp sentence(%{id: :ai, reason: :provider_error}),
    do: gettext("OpenRouter has a failure now. You can continue and check again later.")

  defp sentence(%{id: :ai, reason: :unreachable}),
    do:
      gettext(
        "OpenRouter cannot be reached. Check that the server has access to the internet; you can continue."
      )

  defp sentence(%{id: :ai}),
    do:
      gettext("OpenRouter answered in an unexpected way. You can continue and check again later.")

  defp sentence(%{id: :mail, status: :ok}),
    do: gettext("Configured. Invitations are sent by e-mail.")

  defp sentence(%{id: :mail, variables: variables}),
    do:
      gettext(
        "Not configured. Invitations are copied by hand. Claude and ChatGPT need it to connect. To configure it, set %{variables} before restarting Tejente:",
        variables: Enum.join(variables, ", ")
      )

  defp sentence(%{id: :url, status: :ok, url: url}),
    do: gettext("%{url}, with a secure connection.", url: url)

  defp sentence(%{id: :url, url: url}),
    do:
      gettext(
        "%{url}, without a secure connection. Set TEJENTE_PUBLIC_URL to an https address and restart Tejente:",
        url: url
      )
end
