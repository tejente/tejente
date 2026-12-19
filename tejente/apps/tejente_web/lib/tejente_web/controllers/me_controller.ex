defmodule TejenteWeb.MeController do
  @moduledoc "AUTH7: `GET /api/me` — who the API key identifies (agents and MCP clients check their access)."
  use TejenteWeb, :controller

  alias Tejente.Shared.Actor

  def show(conn, _params) do
    case conn.assigns.current_actor do
      %Actor{kind: :anonymous} ->
        TejenteWeb.ApiAuth.unauthorized(conn)

      %Actor{} = actor ->
        json(conn, TejenteWeb.ActorJSON.render(actor))
    end
  end
end
