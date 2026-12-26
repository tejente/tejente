defmodule TejenteWeb.Test.EmailCode do
  @moduledoc """
  ON37: what "Me, with another account" sends once the e-mail is confirmed. Asks for the code as the page
  does and reads it from the mail that reaches the test (`MailCapture`).
  """
  import Phoenix.ConnTest

  @endpoint TejenteWeb.Endpoint

  @doc "Asks for a code for `email`: `%{request_id, code}`, or nil when none was sent."
  def ask(conn, email) do
    conn =
      post(conn, "/setup/administrator/code", %{"who" => "me", "admin" => %{"email" => email}})

    with [_, id] <-
           Regex.run(~r/name="admin\[request_id\]" value="([^"]+)"/, conn.resp_body || ""),
         code when is_binary(code) <- received(email) do
      %{"request_id" => id, "code" => code}
    else
      _ -> nil
    end
  end

  defp received(email) do
    to = email |> String.trim() |> String.downcase()

    receive do
      {:mail, %{to: ^to, text: text}} -> Regex.run(~r/\b\d{6}\b/, text) |> hd()
    after
      0 -> nil
    end
  end

  @doc "`params` of \"Me\" with a code of its e-mail, or as they are when none could be sent."
  def confirmed(conn, %{"who" => "me", "admin" => %{"email" => email} = admin} = params)
      when is_binary(email) do
    case ask(conn, email) do
      nil -> params
      code -> %{params | "admin" => Map.merge(admin, code)}
    end
  end

  def confirmed(_conn, params), do: params
end
