defmodule TejenteWeb.SystemCheckLive do
  @moduledoc """
  The system check after the onboarding (WB23): the same checks and texts as `SetupLive` (ON5), run when the
  page opens and on "Check again", off the LiveView. Only who may create networks gets in. What it said is
  kept for the tile of the menu of the instance.
  """
  use TejenteWeb, :live_view

  alias TejenteWeb.{Cajetin, Setup}
  alias TejenteWeb.Setup.{CheckReport, Checks, LastRun}

  @impl true
  def mount(_params, session, socket) do
    socket =
      assign(socket,
        page_title: gettext("System check"),
        email: Setup.email(socket.assigns.current_actor),
        session_key: LastRun.key(session),
        results: nil,
        checking: true
      )

    {:ok, if(connected?(socket), do: check(socket), else: socket)}
  end

  @impl true
  def handle_event("recheck", _params, %{assigns: %{checking: false}} = socket),
    do: {:noreply, check(socket)}

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  @impl true
  def handle_async(:checks, {:ok, results}, socket),
    do: {:noreply, assign(socket, results: results, checking: false)}

  def handle_async(:checks, {:exit, _reason}, socket),
    do: {:noreply, assign(socket, results: :failed, checking: false)}

  defp check(socket) do
    # read here: the check runs in another process, which knows neither
    asker = %{email: socket.assigns.email, locale: Gettext.get_locale(TejenteWeb.Gettext)}

    key = socket.assigns.session_key

    # kept by the runner, not by this page, which may be closed before the run ends
    socket
    |> assign(results: nil, checking: true)
    |> start_async(:checks, fn -> Checks.run(asker, &LastRun.put(key, &1)) end)
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.instance flash={@flash} active={:system} {header_assigns(assigns)}>
      <CheckReport.report results={@results} checking={@checking} />
      <div class="cj-actions">
        <Cajetin.button id="system-recheck" type="button" phx-click="recheck" disabled={@checking}>
          {gettext("Check again")}
        </Cajetin.button>
      </div>
    </Layouts.instance>
    """
  end
end
