defmodule TejenteWeb.RequireMail do
  @moduledoc """
  PWR1: without mail configured the recovery by e-mail does not exist: its routes answer `404` and the
  sign-in page keeps telling the person to ask whoever administers the network.
  """
  @behaviour Plug

  import Plug.Conn

  alias TejenteWeb.Mail

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    if Mail.enabled?() do
      conn
    else
      conn
      |> put_status(:not_found)
      |> Phoenix.Controller.put_view(html: TejenteWeb.ErrorHTML)
      |> Phoenix.Controller.render(:"404")
      |> halt()
    end
  end
end
