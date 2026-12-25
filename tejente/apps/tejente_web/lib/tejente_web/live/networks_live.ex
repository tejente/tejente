defmodule TejenteWeb.NetworksLive do
  @moduledoc """
  The picker of networks (states 3, 4 and 5 of the mock-up `AccesoRedes`, WB6): one card per network
  with the member's papel, the network's state and what it has to decide there. A single network is
  entered directly (unless the user asks for the list with `?todas=1`); none shows how to get in, except to
  who may create networks, who is taken to the onboarding or the administration (ON4). With registration open, who has no network of their
  own is offered to create it (OR8).
  """
  use TejenteWeb, :live_view

  alias Tejente.Networks.Memberships.Application.ListMyNetworks
  alias Tejente.Shared.Actor
  alias TejenteWeb.{Cajetin, LegalAcceptance, Net, OpenRegistration, Setup}

  @impl true
  def mount(params, _session, socket) do
    {:ok, networks} = ListMyNetworks.run(Actor.principal_id(socket.assigns.current_actor))

    cond do
      match?([_], networks) and not is_map_key(params, "todas") ->
        {:ok, push_navigate(socket, to: ~p"/n/#{hd(networks).id}")}

      networks == [] and Setup.may_create?(socket.assigns.current_actor) ->
        {:ok, push_navigate(socket, to: Setup.landing(socket.assigns.current_actor))}

      true ->
        {:ok,
         assign(socket,
           page_title: gettext("Your networks"),
           may_open: OpenRegistration.available?(socket.assigns.current_actor),
           legal_pending: LegalAcceptance.pending(socket.assigns.current_actor),
           networks: Enum.map(networks, &with_pending(&1, socket.assigns.current_actor))
         )}
    end
  end

  defp with_pending(%{status: :active} = n, actor),
    do: Map.put(n, :pending, Net.pending(n.id, actor))

  defp with_pending(n, _actor), do: Map.put(n, :pending, nil)

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.access
      flash={@flash}
      current_actor={@current_actor}
      legal_pending={@legal_pending}
      return_to={~p"/networks?todas=1"}
    >
      <h1 class="text-2xl font-bold">{gettext("Your networks")}</h1>
      <Cajetin.empty :if={@networks == []}>
        <p id="no-networks">
          {gettext("You do not belong to any network yet. Ask to be added with your e-mail.")}
        </p>
      </Cajetin.empty>
      <section :for={n <- @networks} class="cj-card" data-network-card={n.id}>
        <div
          class="cj-pad"
          style="display: flex; flex-wrap: wrap; justify-content: space-between; gap: 16px; align-items: flex-start"
        >
          <div>
            <h2 class="text-xl font-bold">{n.name}</h2>
            <div class="cj-label">{n.id}</div>
            <p
              :if={n.description}
              class="network-description"
              style="margin: 8px 0 0; max-width: 60ch"
            >
              {n.description}
            </p>
          </div>
          <Cajetin.button quiet navigate={"/n/#{n.id}/connect"}>
            {gettext("Connect")}
          </Cajetin.button>
        </div>
        <div class="cj-strip">
          <Cajetin.strip_cell label={gettext("Your role")} grow={2}>
            {n.actor_id} · {Layouts.role_label(n.roles)}
          </Cajetin.strip_cell>
          <Cajetin.strip_cell label={gettext("State")}>
            <Cajetin.state_mark state={if n.status == :active, do: :active, else: :suspended} />
          </Cajetin.strip_cell>
          <Cajetin.strip_cell label={gettext("To decide")}>
            <span :if={n.pending && n.pending > 0}>
              <Cajetin.state_mark state={:proposed} /> {gettext("%{count} pending", count: n.pending)}
            </span>
            <span :if={is_nil(n.pending) || n.pending == 0}>—</span>
          </Cajetin.strip_cell>
          <div class="cj-cell" style="flex-grow: 0; display: flex; align-items: center">
            <Cajetin.button navigate={~p"/n/#{n.id}"}>
              {if n.status == :active, do: gettext("Enter"), else: gettext("Enter to read")}
            </Cajetin.button>
          </div>
        </div>
      </section>
      <p :if={@may_open} id="own-network">
        <.link navigate={~p"/sign-up/network"}>{gettext("Create a network of your own")}</.link>
      </p>
    </Layouts.access>
    """
  end
end
