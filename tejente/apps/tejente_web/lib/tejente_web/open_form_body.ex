defmodule TejenteWeb.OpenFormBody do
  @moduledoc """
  The body of what the public page of a form posts (ADR-153), read before the parsers. A body over the limit
  is left unread and marked `:too_large`, which the page answers, in the reader's language, before anything
  of the link is looked at. What was read is kept behind a function in `conn.private`, never among the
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
  def call(%Plug.Conn{method: "POST", path_info: [first, _]} = conn, _opts) do
    if public?(first), do: read(conn), else: conn
  end

  def call(conn, _opts), do: conn

  # as the router reads the path: `/%66/send` is `/f/send` too
  defp public?(segment) do
    URI.decode(segment) == "f"
  rescue
    ArgumentError -> false
  end

  defp read(conn) do
    case read_body(conn, length: @max_bytes, read_length: @max_bytes) do
      {:ok, body, conn} -> keep(conn, decode(body))
      {:more, _, conn} -> keep(conn, :too_large)
      {:error, _} -> keep(conn, %{})
    end
  end

  defp keep(conn, fields),
    do: put_private(%{conn | body_params: %{}}, :open_form, fn -> fields end)

  defp decode(body) do
    case Jason.decode(body) do
      {:ok, %{} = fields} -> fields
      _ -> %{}
    end
  end
end
