defmodule TejenteWeb.RequestLog do
  @moduledoc """
  The request log of the links that carry their token in the path (R12): an invitation and the signed
  links of `TejenteWeb.SignedLinks`. The lines are those of `Phoenix.Logger` with `#{"[FILTERED]"}` in
  place of the token.

  `level/1` silences Phoenix for those paths (`Plug.Telemetry`'s `:log`), and the plug, mounted right
  after it, writes the two lines. `conn.request_path` is never rewritten. Nothing here may raise:
  `:telemetry` detaches a handler that fails. So the segments are matched as they come, not decoded.
  A link under a new path is added to `hidden_path/1`.
  """
  @behaviour Plug

  import Plug.Conn

  require Logger

  @filtered "[FILTERED]"
  @signed ~w(uploads downloads diagrams)

  @doc "The path of `path_info` with the token hidden, or `:none` when it carries no token."
  @spec hidden_path([String.t()]) :: {:ok, String.t()} | :none
  def hidden_path(["invitations", _token | rest]),
    do: {:ok, join(["invitations", @filtered | rest])}

  def hidden_path(["n", network, kind, _token | rest]) when kind in @signed,
    do: {:ok, join(["n", network, kind, @filtered | rest])}

  def hidden_path(_path_info), do: :none

  defp join(segments), do: "/" <> Enum.join(segments, "/")

  @doc false
  def level(conn), do: if(hidden_path(conn.path_info) == :none, do: :info, else: false)

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    case hidden_path(conn.path_info) do
      {:ok, path} ->
        start = System.monotonic_time()
        Logger.info(fn -> [conn.method, ?\s, path] end)

        conn
        |> put_private(__MODULE__, start)
        |> register_before_send(fn conn ->
          answered(conn.state, conn.status, start)
          conn
        end)

      :none ->
        conn
    end
  end

  @doc """
  Writes the line of the answer to an error raised before the router, which is rendered on a
  connection that does not carry the callback of the plug. Nothing for the other paths.
  """
  def failed(conn, error) do
    with start when start != nil <- conn.private[__MODULE__],
         do: answered(:set, Plug.Exception.status(error), start)
  end

  defp answered(state, status, start) do
    duration = System.monotonic_time() - start

    Logger.info(fn ->
      type = if state == :set_chunked, do: "Chunked", else: "Sent"
      code = status |> Plug.Conn.Status.code() |> Integer.to_string()
      [type, ?\s, code, " in ", Phoenix.Logger.duration(duration)]
    end)
  end
end
