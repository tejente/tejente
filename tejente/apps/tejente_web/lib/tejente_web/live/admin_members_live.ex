defmodule TejenteWeb.AdminMembersLive do
  @moduledoc """
  AH6: the members of one network for the instance admin, reached from the list of networks: who is in, with
  the e-mail of each account, a link to reset a password (F1) and one to create an account with a password.
  The instance admin has no membership (ADR-032), so it is only a reader here: it neither edits roles nor
  sees the last access, which belongs to the admin of the network (AH4). The route needs
  `networks.network.list`.
  """
  use TejenteWeb, :live_view

  alias Tejente.Networks.Memberships.Application.ListDirectory
  alias Tejente.Shared.Actor
  alias TejenteWeb.{Cajetin, Directory}

  @impl true
  def mount(%{"network" => network}, _session, socket) do
    case ListDirectory.run(%{actor: Actor.system(), network: network}) do
      {:ok, directory} ->
        emails = Directory.emails(directory.members)

        {:ok,
         assign(socket,
           page_title: gettext("Members of %{network}", network: network),
           network: network,
           members: directory.members,
           emails: emails
         )}

      {:error, _} ->
        {:ok,
         socket
         |> put_flash(:error, gettext("We could not find that network."))
         |> push_navigate(to: "/admin/networks")}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.access flash={@flash} current_actor={@current_actor}>
      <p class="cj-label">
        <.link id="back" navigate={~p"/admin/networks"}>{gettext("← Networks of the instance")}</.link>
      </p>
      <Cajetin.page_header
        title={gettext("Members of %{network}", network: @network)}
        intro={
          gettext("Who is in the network. From here a password is reset or an account is created.")
        }
      >
        <:actions>
          <Cajetin.button id="new-account" navigate={"/admin/networks/#{@network}/accounts/new"}>
            {gettext("Sign up with a password")}
          </Cajetin.button>
        </:actions>
      </Cajetin.page_header>

      <Cajetin.empty :if={@members == []}>
        {gettext("This network has no members yet.")}
      </Cajetin.empty>
      <div :if={@members != []} class="cj-table-wrap">
        <table class="cj-table">
          <thead>
            <tr>
              <th>{gettext("Member")}</th><th>{gettext("Type")}</th><th>{gettext("Roles")}</th><th>
              </th>
            </tr>
          </thead>
          <tbody>
            <tr :for={m <- @members} data-member={m.actor_id}>
              <td>
                <strong>{m.name}</strong>
                <span :if={m.name != m.actor_id} class="cj-label">({m.actor_id})</span>
                <br /><span class="cj-label">{@emails[m.user_id]}</span>
              </td>
              <td>{if m.kind == :agent, do: gettext("Agent"), else: gettext("Person")}</td>
              <td>{roles_text(m.roles)}</td>
              <td>
                <.link
                  :if={m.kind == :person}
                  id={"reset-#{m.actor_id}"}
                  navigate={"/admin/networks/#{@network}/members/#{m.actor_id}/reset"}
                >{gettext("Reset password")}</.link>
              </td>
            </tr>
          </tbody>
        </table>
      </div>
    </Layouts.access>
    """
  end

  defp roles_text([]), do: "—"
  defp roles_text(roles), do: Enum.map_join(roles, ", ", &Layouts.role_label([&1]))
end
