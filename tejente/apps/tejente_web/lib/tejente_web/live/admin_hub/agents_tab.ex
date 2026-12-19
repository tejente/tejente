defmodule TejenteWeb.AdminHub.AgentsTab do
  @moduledoc """
  The Agentes tab of the admin hub (AG1..AG5; design `Admin`): every API key and OAuth connection of the network
  with its owner, name, kind, profile, creation, expiry and last use, and a button to revoke one after a
  confirmation. Never a secret or a hash (`AgentsAdmin` builds rows without them). The hub sits inside
  `NetScope :admin`, and `AgentsAdmin` reads the membership flag again on every list and every revoke, so an admin
  demoted while the page is open gets a refusal.
  """
  use TejenteWeb, :live_component

  alias TejenteWeb.{AgentsAdmin, Cajetin, Format}

  @impl true
  def update(assigns, socket) do
    socket = assign(socket, assigns)

    socket =
      if Map.has_key?(socket.assigns, :agents),
        do: socket,
        else: assign(socket, agents: [], info: nil, error: nil)

    {:ok, load(socket)}
  end

  @impl true
  def handle_event("revoke", %{"kind" => kind, "id" => id}, socket) do
    case AgentsAdmin.revoke(socket.assigns.current_actor, socket.assigns.network, kind, id) do
      :ok ->
        {:noreply,
         socket
         |> assign(
           info: gettext("Agent revoked: it will not get in on its next call."),
           error: nil
         )
         |> load()}

      {:error, error} ->
        {:noreply, socket |> assign(error: message(error), info: nil) |> load()}
    end
  end

  defp load(socket) do
    case AgentsAdmin.list(socket.assigns.current_actor, socket.assigns.network) do
      {:ok, agents} ->
        assign(socket, agents: agents)

      {:error, error} ->
        assign(socket, agents: [], error: socket.assigns.error || message(error))
    end
  end

  defp message(:not_found), do: not_found()
  defp message({:not_found, _, _}), do: not_found()
  defp message({:invalid, _, _}), do: not_found()
  defp message(_), do: gettext("You are not allowed to manage the agents of this network.")

  defp not_found, do: gettext("That agent was not found in this network.")

  # dates as the active language writes them
  defp date(%DateTime{} = at), do: Format.date(at)
  defp expiry(nil), do: gettext("No expiry")
  defp expiry(at), do: date(at)
  defp last_used(nil), do: gettext("Never")
  defp last_used(at), do: Format.datetime(at)

  defp kind_label(:key), do: gettext("Key")
  defp kind_label(:connection), do: gettext("Connection")

  defp row_id(agent), do: "agent-#{agent.kind}-#{agent.id}"

  @impl true
  def render(assigns) do
    ~H"""
    <div id="agents">
      <Cajetin.page_header
        level={2}
        title={gettext("Agents")}
        intro={
          gettext(
            "The keys and connections people in this network use to work from their agent. Revoking one does not touch the account or the other agents of its owner."
          )
        }
      />

      <Cajetin.notice :if={@info} kind={:ok}>✓ {@info}</Cajetin.notice>
      <Cajetin.notice :if={@error} kind={:warn}>! {@error}</Cajetin.notice>

      <div class="cj-table-wrap">
        <table :if={@agents != []} class="cj-table">
          <thead>
            <tr>
              <th>{gettext("Owner")}</th>
              <th>{gettext("Agent")}</th>
              <th>{gettext("Type")}</th>
              <th>{gettext("Profile")}</th>
              <th>{gettext("Created")}</th>
              <th>{gettext("Expires")}</th>
              <th>{gettext("Last used")}</th>
              <th></th>
            </tr>
          </thead>
          <tbody>
            <tr :for={agent <- @agents} id={row_id(agent)}>
              <td>
                <%= if agent.owner do %>
                  {agent.owner}
                <% else %>
                  <span class="cj-small">{gettext("No longer a member")}</span>
                <% end %>
              </td>
              <td>
                <strong>{agent.name}</strong>
                <div :if={agent.prefix} class="cj-key-prefix">ak_{agent.prefix}_…</div>
              </td>
              <td>{kind_label(agent.kind)}</td>
              <td><Cajetin.profile_mark profile={agent.profile} /></td>
              <td>{date(agent.inserted_at)}</td>
              <td>{expiry(agent.expires_at)}</td>
              <td>{last_used(agent.last_used_at)}</td>
              <td>
                <button
                  id={"revoke-#{agent.kind}-#{agent.id}"}
                  class="cj-btn cj-btn-quiet"
                  type="button"
                  phx-click="revoke"
                  phx-target={@myself}
                  phx-value-kind={if agent.kind == :key, do: "key", else: "connection"}
                  phx-value-id={agent.id}
                  data-confirm={
                    if agent.kind == :key,
                      do: gettext("Revoke this key? It will stop working at once."),
                      else: gettext("Disconnect this agent? It will stop getting in at once.")
                  }
                >
                  {if agent.kind == :key, do: gettext("Revoke…"), else: gettext("Disconnect…")}
                </button>
              </td>
            </tr>
          </tbody>
        </table>
        <div :if={@agents == []} id="agents-empty" class="cj-empty">
          {gettext("There are no agent keys or connections in this network yet.")}
        </div>
      </div>
    </div>
    """
  end
end
