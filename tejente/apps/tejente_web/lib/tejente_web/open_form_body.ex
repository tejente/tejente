defmodule TejenteWeb.OpenFormBody do
  @moduledoc """
  The body of what the public page of a form posts (ADR-153), read before the parsers. Nothing is done with
  a body over the limit. What was read is kept behind a function in `conn.private`, never among the
  parameters: no log, error page or crash report that prints the connection prints what somebody wrote, nor
  the token of their link. A body that is no JSON object is an empty one, which the page answers as a link
  that does not work.
  """
  @behaviour Plug

  import Plug.Conn

  # a submission holds 64 KB of data (FM4), which JSON escapes may double
  @max_bytes 150_000

  def max_bytes, do: @max_bytes

  @impl true
  def init(opts), do: opts

  @impl true
  def call(%Plug.Conn{method: "POST", path_info: ["f", _]} = conn, _opts) do
    case read_body(conn, length: @max_bytes, read_length: @max_bytes) do
      {:ok, body, conn} -> keep(conn, decode(body))
      {:more, _, conn} -> too_large(conn)
      {:error, _} -> keep(conn, %{})
    end
  end

  def call(conn, _opts), do: conn

  defp keep(conn, fields),
    do: put_private(%{conn | body_params: %{}}, :open_form, fn -> fields end)

  defp decode(body) do
    case Jason.decode(body) do
      {:ok, %{} = fields} -> fields
      _ -> %{}
    end
  end

  # before anything of the link is looked at, so it is the same for every one
  defp too_large(conn) do
    body =
      Jason.encode!(%{
        error: "too_large",
        message: "What you wrote is too large. Shorten the longest texts and send again."
      })

    conn
    |> TejenteWeb.SecretHeaders.call([])
    |> put_resp_content_type("application/json")
    |> send_resp(413, body)
    |> halt()
  end
end
