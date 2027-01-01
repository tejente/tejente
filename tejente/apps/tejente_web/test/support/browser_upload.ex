defmodule TejenteWeb.Test.BrowserUpload do
  @moduledoc """
  The requests of `assets/js/network_import.js` as a browser makes them (NI16): the headers the script sends and
  no other, with the forgery protection of the server on.
  """
  import Phoenix.ConnTest
  import Plug.Conn

  @endpoint TejenteWeb.Endpoint

  @doc "The page at `path` read with `conn`: what follows carries its cookies and its token."
  def open(conn, path) do
    page = get(conn, path)
    [_, token] = Regex.run(~r/name="csrf-token" content="([^"]+)"/, page.resp_body)
    {page, token}
  end

  @doc "`fetch(path, {method, headers, body})`. A map goes as JSON, a binary as the bytes of a part."
  def fetch({page, token}, method, path, body \\ nil) do
    conn =
      page
      |> recycle()
      |> put_private(:plug_skip_csrf_protection, false)
      |> put_req_header("x-csrf-token", token)
      |> put_req_header("accept", "application/json")

    {conn, body} =
      case body do
        nil ->
          {conn, nil}

        %{} ->
          {put_req_header(conn, "content-type", "application/json"), JSON.encode!(body)}

        bytes ->
          {put_req_header(conn, "content-type", "application/octet-stream"), bytes}
      end

    dispatch(conn, @endpoint, method, path, body)
  end
end
