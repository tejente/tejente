defmodule TejenteWeb.NetworkConfigLive do
  @moduledoc "The settings of a network for its administrators (ML6): a second grid, General, E-mail, AI, External systems and Export network."
  use TejenteWeb, :live_view

  import TejenteWeb.MenuTiles

  alias Tejente.Knowledge.ExternalSystems.Application.{Failing, Waiting}

  @impl true
  def mount(_params, _session, socket) do
    failing? =
      case Failing.run(socket.assigns.deps, socket.assigns.current_actor, %{}) do
        {:ok, %{failing: failing}} -> MapSet.size(failing) > 0
        _ -> false
      end

    # NI22: one that a workflow uses is pending since an import
    waiting =
      case Waiting.run(socket.assigns.deps, socket.assigns.current_actor) do
        {:ok, %{waiting: waiting}} -> Enum.count(waiting, & &1.used?)
        _ -> 0
      end

    {:ok,
     assign(socket,
       page_title: pgettext("network menu", "Settings"),
       systems_note: systems_note(failing?, waiting)
     )}
  end

  defp systems_note(true, _waiting), do: {:bad, gettext("A system is failing")}
  defp systems_note(false, 0), do: nil

  defp systems_note(false, waiting),
    do: {:warn, ngettext("%{count} to confirm", "%{count} to confirm", waiting)}

  @impl true
  def handle_info(_message, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.net flash={@flash} active={:admin} {net_assigns(assigns)}>
      <div class="cj-page-head">
        <h1 class="cj-page-title">{pgettext("network menu", "Settings")}</h1>
      </div>
      <div class="cj-menu-grid">
        <.tile
          id="general"
          path={~p"/n/#{@network}/settings/network"}
          label={gettext("General")}
          text={gettext("Name, language and limits")}
        />
        <.tile
          id="email"
          path={~p"/n/#{@network}/settings/email"}
          label={gettext("E-mail")}
          text={gettext("The mail the network sends with")}
        />
        <.tile
          id="ai"
          path={~p"/n/#{@network}/settings/ai"}
          label={gettext("AI")}
          text={gettext("The OpenRouter key its AI is paid with")}
          note={ai_note(@ai_key_alert)}
        />
        <.tile
          id="systems"
          path={~p"/n/#{@network}/settings/systems"}
          label={gettext("External systems")}
          text={gettext("Where the cases of the network may be sent")}
          note={@systems_note}
          note_under
        />
        <.tile
          id="export"
          path={~p"/n/#{@network}/settings/export"}
          label={gettext("Export network")}
          text={gettext("Everything in the network, as a zip file")}
        />
      </div>
    </Layouts.net>
    """
  end

  defp ai_note(:missing), do: {:warn, gettext("Key missing")}
  defp ai_note(:failing), do: {:bad, gettext("The key does not work")}
  defp ai_note(:spent), do: {:bad, gettext("Credit spent")}
  defp ai_note(:capped), do: {:bad, gettext("Monthly limit reached")}
  defp ai_note(nil), do: nil
end
