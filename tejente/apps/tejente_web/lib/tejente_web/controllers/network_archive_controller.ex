defmodule TejenteWeb.NetworkArchiveController do
  @moduledoc """
  `GET /n/:network/exports/:id/download` (NX2, NX10): the export of a whole network. There is no link with a
  token: the address only says which export, and each request is of a person signed in on the web who is then
  an administrator of that network. Anything else is not found, with no word of why.
  """
  use TejenteWeb, :controller

  alias Tejente.Knowledge.Exports.Application.Download
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Shared.Actor
  alias TejenteWeb.{Composition, CustodyPlug}

  def show(conn, %{"network" => network, "id" => id}) do
    with %Actor{kind: :user} = actor <- conn.assigns[:current_actor],
         {:ok, config, _status} <- Composition.load_config(network),
         deps = Composition.deps(network, config, caller: %{actor: "system"}),
         {:ok, export} <- Download.run(deps, actor, id) do
      CustodyPlug.send_download(conn, deps.scope, export)
    else
      {:error, %DomainError{code: :content_unavailable, message: message}} ->
        conn |> put_status(:conflict) |> text(message)

      _ ->
        conn |> put_status(:not_found) |> text("Not found")
    end
  end
end
