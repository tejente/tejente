defmodule TejenteWeb.AdminHub.AreasTab do
  @moduledoc """
  The Áreas tab of the admin hub (AR1, AH1, AH5): the tree of areas with who answers for each and how it is
  written, a link to the editor of each one (`AreaLive`) and one to create a new area. It changes nothing
  itself; it only reads the configuration the core uses.
  """
  use TejenteWeb, :live_component

  alias Tejente.Networks.Networks.Application.LoadNetworkConfig
  alias TejenteWeb.{AreaView, Cajetin}

  @impl true
  def update(assigns, socket) do
    {:ok, config} = LoadNetworkConfig.run(assigns.network)
    {:ok, socket |> assign(assigns) |> assign(areas: config.areas)}
  end

  attr :areas, :list, required: true
  attr :parent, :string, default: nil
  attr :network, :string, required: true

  defp tree(assigns) do
    ~H"""
    <ul class="cj-tree" style="list-style: none; margin: 0; padding: 0">
      <li
        :for={a <- AreaView.children(@areas, @parent)}
        data-area={a["id"]}
        style="border-top: 1px solid var(--cj-ink); padding: 10px 14px"
      >
        <.link id={"edit-area-#{a["id"]}"} navigate={"/n/#{@network}/admin/areas/#{a["id"]}"}>
          <strong>{a["id"]}</strong>
        </.link>
        <Cajetin.state_mark state={if a["status"] == "retiring", do: :proposed, else: :active} />
        <span :if={a["status"] == "retiring"} class="cj-label">{gettext("retiring")}</span>
        <div class="cj-label">
          {gettext("Answered by %{role}", role: Layouts.role_label([a["owner"]]))} · {AreaView.how(
            AreaView.level(a)
          )}
        </div>
        <div style="margin-left: 20px">
          <.tree areas={@areas} parent={a["id"]} network={@network} />
        </div>
      </li>
    </ul>
    """
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div id="areas">
      <h2 class="font-bold">{gettext("Areas of the network")}</h2>
      <p class="cj-label">
        {gettext("The tree of areas, who answers for each one and how it is written.")}
      </p>
      <div class="cj-card" id="tree">
        <.tree areas={@areas} network={@network} />
        <Cajetin.empty :if={@areas == []}>{gettext("There are no areas yet.")}</Cajetin.empty>
        <div class="cj-pad">
          <span
            :if={@read_only}
            id="new-area"
            class="cj-btn"
            aria-disabled="true"
            style="opacity: 0.5"
          >{gettext("New area")}</span>
          <Cajetin.button :if={!@read_only} id="new-area" navigate={"/n/#{@network}/admin/areas/new"}>
            {gettext("New area")}
          </Cajetin.button>
        </div>
      </div>
    </div>
    """
  end
end
