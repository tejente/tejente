defmodule TejenteWeb.LegacyRedirectController do
  @moduledoc """
  The old addresses of screens that moved (UX1, CN5), so bookmarks and links already sent keep working.
  Nothing is checked here for a network address: the target screen does.
  """
  use TejenteWeb, :controller

  import TejenteWeb.Auth, only: [require_authenticated: 2]

  alias Tejente.Networks.Memberships.Application.ListMyNetworks
  alias Tejente.Shared.Actor

  plug :require_authenticated when action in [:connect_global]

  def decide(conn, %{"network" => network}), do: redirect(conn, to: ~p"/n/#{network}/decide")

  # the query goes with it: it says what the page is waiting for (ON30, ON34)
  def welcome_agent(conn, %{"network" => network}),
    do: redirect(conn, to: ~p"/n/#{network}/welcome?#{conn.query_params}")

  # F8a: the Mapa is gone; every address under it leads to Explorar.
  def explore(conn, %{"network" => network}), do: redirect(conn, to: ~p"/n/#{network}/explore")

  # AH2: the screens of the administration are the tabs of one hub; the hub checks who may enter.
  def admin_areas(conn, params), do: admin(conn, params, "areas")
  def admin_members(conn, params), do: admin(conn, params, "members")
  def admin_roles(conn, params), do: admin(conn, params, "roles")
  def admin_costs(conn, params), do: admin(conn, params, "costs")

  defp admin(conn, %{"network" => network}, tab),
    do: redirect(conn, to: ~p"/n/#{network}/admin?#{[tab: tab]}")

  def connect(conn, %{"network" => network}), do: redirect(conn, to: ~p"/n/#{network}/connect")

  # The old global page of keys: keys belong to a network now. A person with one network goes to its
  # Conectar; with several (or none) they choose first.
  def connect_global(conn, _params) do
    {:ok, networks} = ListMyNetworks.run(Actor.principal_id(conn.assigns.current_actor))

    case networks do
      [only] ->
        redirect(conn, to: ~p"/n/#{only.id}/connect")

      _ ->
        conn
        |> put_flash(:info, gettext("API keys are managed inside each network."))
        |> redirect(to: ~p"/networks?todas=1")
    end
  end
end
