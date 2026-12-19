defmodule TejenteWeb.NetworkExportController do
  @moduledoc "WB15: the instance admin downloads a network's configuration (`network.json`: areas and members, never claims)."
  use TejenteWeb, :controller

  alias Tejente.Networks.Networks.Application.ExportNetwork

  def show(conn, %{"id" => id}) do
    case ExportNetwork.run(%{actor: conn.assigns.current_actor, id: id}) do
      {:ok, export} ->
        conn
        |> put_resp_content_type("application/json")
        |> put_resp_header("content-disposition", ~s(attachment; filename="#{id}.json"))
        |> send_resp(200, JSON.encode!(export))

      {:error, _} ->
        conn |> put_status(:not_found) |> text("Not found")
    end
  end
end
