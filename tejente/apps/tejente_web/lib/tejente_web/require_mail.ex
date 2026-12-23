defmodule TejenteWeb.RequireMail do
  @moduledoc """
  PWR1, ML9: with no mail anywhere (neither the instance nor an active network) the recovery by e-mail does not
  exist: its routes answer `404` and the sign-in page keeps telling the person to ask whoever administers the
  network.
  """
  @behaviour Plug

  import Plug.Conn

  alias TejenteWeb.Mail.AccountMail

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    if AccountMail.available?() do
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
