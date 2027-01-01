defmodule TejenteWeb.NetScope do
  @moduledoc """
  The network of a screen (WB4, ADR-031/032): `on_mount {NetScope, :network}` turns the user of the
  session and the `:network` of the path into the member of that network, its configuration and the
  `Deps` of the core, and keeps the screen fresh when the network has something new.

  Assigns: `network`, `network_name`, `member` (domain actor), `me` (roles and areas it decides in),
  `deps`, `admin` (network admin: areas and members), `ai_key_alert` (AIK4, AIK6, only for its admins),
  `ends_at` (OR13, only for its admins: when the network is deleted), `indexing` (NI23: the search still being built
  after an import), `legal_pending` (LT14), `read_only` (suspended network), `networks` (the
  user's), `member_name`, `inbox_count`.

  A user who is not a member and a network that does not exist look the same: back to the picker
  with "no encuentras esa red". The instance admin has no membership, so it never gets in.
  """
  use TejenteWeb, :verified_routes
  use Gettext, backend: TejenteWeb.Gettext

  import Phoenix.Component, only: [assign: 2]

  alias Phoenix.LiveView
  alias Tejente.Knowledge.Shared.Application.Me
  alias Tejente.Networks.Memberships.Application.{ListDirectory, ListMyNetworks, ResolveMember}
  alias Tejente.NetworksContracts.{MemberRemoved, RoleExpired}
  alias Tejente.Shared.Actor
  alias TejenteWeb.{Auth, Composition, LegalAcceptance, Net, NetworkAiKey, OpenRegistration}
  alias TejenteWeb.PubSubRelay

  def on_mount(:network, %{"network" => network}, session, socket) do
    case Auth.on_mount(:require_authenticated, %{}, session, socket) do
      {:halt, socket} -> {:halt, socket}
      {:cont, socket} -> enter(socket, network)
    end
  end

  # The administration screens of a network: only its admins (MB1); others go back to the network.
  def on_mount(:admin, _params, _session, socket) do
    if socket.assigns.admin do
      {:cont, socket}
    else
      {:halt,
       socket
       |> LiveView.put_flash(
         :error,
         dgettext("errors", "Only the administrators of the network can enter there.")
       )
       |> LiveView.redirect(to: "/n/#{socket.assigns.network}")}
    end
  end

  @doc "What `Layouts.net` needs from the assigns of a network screen."
  def net_assigns(assigns),
    do:
      Map.take(assigns, [
        :network,
        :network_name,
        :member_name,
        :inbox_count,
        :read_only,
        :ai_key_alert,
        :ends_at,
        :indexing,
        :legal_pending,
        :current_path
      ])

  # The name the network gives the member, for the avatar.
  defp member_name(actor, network, actor_id) do
    case ListDirectory.run(%{actor: actor, network: network}) do
      {:ok, %{members: members}} ->
        Enum.find_value(members, actor_id, &(&1.actor_id == actor_id && &1.name))

      _ ->
        actor_id
    end
  end

  @doc """
  The member, what the network lets them do and the `Deps` of the core, read again: a screen that stayed
  open asks with the configuration of now (FM29). `{:gone, socket}` when they are no longer a member.
  """
  def reload(socket) do
    %{current_actor: actor, network: network} = socket.assigns

    with {:ok, member} <-
           ResolveMember.run(%{user_id: Actor.principal_id(actor), network: network}),
         {:ok, config, _status} <- Composition.load_config(member.network) do
      {:ok,
       assign(socket,
         member: member.actor,
         admin: member.admin,
         read_only: member.network_status != :active,
         deps: Composition.deps(member.network, config, caller: Composition.caller(member, actor))
       )}
    else
      _ -> {:gone, lost(socket)}
    end
  end

  defp enter(socket, network) do
    user_id = Actor.principal_id(socket.assigns.current_actor)

    with {:ok, member} <- ResolveMember.run(%{user_id: user_id, network: network}),
         {:ok, config, _status} <- Composition.load_config(member.network) do
      {:cont, scoped(socket, user_id, member, config)}
    else
      _ -> {:halt, lost(socket)}
    end
  end

  defp scoped(socket, user_id, member, config) do
    deps =
      Composition.deps(member.network, config,
        caller: Composition.caller(member, socket.assigns.current_actor)
      )

    {:ok, me} = Me.run(deps, member.actor.id)
    {:ok, networks} = ListMyNetworks.run(user_id)

    socket =
      assign(socket,
        network: member.network,
        network_name:
          Enum.find_value(networks, member.network, &(&1.id == member.network && &1.name)),
        member: member.actor,
        member_name: member_name(socket.assigns.current_actor, member.network, member.actor.id),
        me: me,
        deps: deps,
        legal_pending: LegalAcceptance.pending(socket.assigns.current_actor),
        admin: member.admin,
        read_only: member.network_status != :active,
        networks: networks,
        indexing: deps.network_status.indexing(deps.scope),
        inbox_count: Net.inbox_count(deps, me, socket.assigns.current_actor),
        documents_count: Net.documents_count(deps, member.actor.id, socket.assigns.current_actor),
        work_count: Net.work_count(deps, member.actor.id, socket.assigns.current_actor)
      )

    socket =
      assign(socket,
        ai_key_alert: NetworkAiKey.alert(socket.assigns),
        ends_at: OpenRegistration.ends_at(socket.assigns)
      )

    # UX5: the language dropdown comes back to the address being seen
    socket = LiveView.attach_hook(socket, :current_path, :handle_params, &current_path/3)

    if LiveView.connected?(socket) do
      PubSubRelay.subscribe(member.network)
      LiveView.attach_hook(socket, :net_scope, :handle_info, &refresh/2)
    else
      socket
    end
  end

  defp current_path(_params, uri, socket) do
    %URI{path: path, query: query} = URI.parse(uri)
    path = if query, do: path <> "?" <> query, else: path
    {:cont, assign(socket, current_path: path)}
  end

  # The nav counter follows the network; the screen reloads its own data in its `handle_info`. Both read
  # after the notices already waiting are dropped, so what those told is in this one (PF3).
  defp refresh({:network_changed, network}, socket) do
    drop_waiting(network)

    {:cont,
     assign(socket,
       ai_key_alert: NetworkAiKey.alert(socket.assigns),
       ends_at: OpenRegistration.ends_at(socket.assigns),
       indexing: socket.assigns.deps.network_status.indexing(socket.assigns.deps.scope),
       inbox_count:
         Net.inbox_count(socket.assigns.deps, socket.assigns.me, socket.assigns.current_actor),
       work_count:
         Net.work_count(
           socket.assigns.deps,
           socket.assigns.member.id,
           socket.assigns.current_actor
         )
     )}
  end

  # A member who is removed leaves at once (MB3): their next request would be refused anyway.
  defp refresh(
         {:domain_event, %MemberRemoved{actor_id: actor_id}},
         %{assigns: %{member: %{id: actor_id}}} = socket
       ) do
    {:halt,
     socket
     |> LiveView.put_flash(:error, "Ya no perteneces a esa red.")
     |> LiveView.push_navigate(to: "/networks")}
  end

  # SPRINT-030: the member whose role assignment just expired is told in the screen they have open.
  defp refresh(
         {:domain_event, %RoleExpired{actor_id: actor_id, role_id: role_id}},
         %{assigns: %{member: %{id: actor_id}}} = socket
       ) do
    {:cont,
     LiveView.put_flash(
       socket,
       :info,
       dgettext("errors", "Your role %{role} has expired in this network.", role: role_id)
     )}
  end

  defp refresh(_message, socket), do: {:cont, socket}

  defp drop_waiting(network) do
    receive do
      {:network_changed, ^network} -> drop_waiting(network)
    after
      0 -> :ok
    end
  end

  defp lost(socket) do
    socket
    |> LiveView.put_flash(:error, "No encuentras esa red.")
    |> LiveView.redirect(to: "/networks")
  end
end
