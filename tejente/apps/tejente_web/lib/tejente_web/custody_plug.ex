defmodule TejenteWeb.CustodyPlug do
  @moduledoc """
  `PUT /n/:network/uploads/:token` and `GET /n/:network/downloads/:token` (CU6, CU13): the bytes
  of a document, outside the MCP call. It runs before the body parsers, so an upload is read as
  it is. A download is always an attachment of unknown type: a stored file is never rendered.
  """
  @behaviour Plug

  import Plug.Conn

  alias Tejente.Knowledge.Documents.Application.{Deposit, GetDocument}
  alias Tejente.Networks.Memberships.Application.ResolveMember
  alias TejenteWeb.{Composition, CustodyLimits, SignedLinks}
  alias TejenteWeb.Mcp.ToolKit

  @impl true
  def init(opts), do: opts

  @impl true
  def call(%{method: "PUT", path_info: ["n", network, "uploads", token]} = conn, _opts),
    do: conn |> upload(network, token) |> halt()

  def call(%{method: "GET", path_info: ["n", network, "downloads", token]} = conn, _opts),
    do: conn |> download(network, token) |> halt()

  def call(conn, _opts), do: conn

  defp upload(conn, network, token) do
    with {:ok, claims} <- claims(:upload, network, token),
         {:ok, deps, actor} <- member(claims),
         request_id = "upload:" <> claims.nonce,
         nil <- used(deps, request_id),
         :ok <- within_maximum(claims.size),
         {:ok, bytes, conn} <- body(conn, claims.size),
         :ok <- announced(bytes, claims) do
      file = %{content: bytes, name: claims.cmd.name, media_type: claims.cmd.media_type}

      cmd =
        claims.cmd
        |> Map.drop([:size, :sha256, :name, :media_type])
        |> Map.merge(%{request_id: request_id, file: file})

      case Deposit.run(deps, actor, cmd, Map.take(claims, [:key, :key_id])) do
        {:ok, result} -> json(conn, 201, ToolKit.output(result))
        {:error, error} -> error(conn, 422, to_string(error.code), error.message)
      end
    else
      {:used, _} -> error(conn, 409, "link_used", "This upload link was already used")
      {:error, status, code, message} -> error(conn, status, code, message)
    end
  end

  defp download(conn, network, token) do
    with {:ok, claims} <- claims(:download, network, token),
         {:ok, deps, actor} <- member(claims),
         {:ok, got} <-
           GetDocument.run(
             deps,
             actor,
             Map.take(claims, [:document_id, :version]),
             claims |> Map.take([:key, :key_id]) |> Map.put(:content, :raw)
           ) do
      send_file_body(conn, got.name, got.raw)
    else
      {:error, status, code, message} -> error(conn, status, code, message)
      {:error, error} -> error(conn, 404, to_string(error.code), error.message)
    end
  end

  @doc "Sends bytes as a download."
  def send_file_body(conn, name, bytes) do
    conn
    |> put_resp_header("content-type", "application/octet-stream")
    |> put_resp_header("x-content-type-options", "nosniff")
    |> put_resp_header("cache-control", "no-store")
    |> put_resp_header(
      "content-disposition",
      "attachment; filename*=UTF-8''" <> URI.encode(name, &URI.char_unreserved?/1)
    )
    |> send_resp(200, bytes)
  end

  defp claims(kind, network, token) do
    case SignedLinks.verify(kind, token) do
      {:ok, %{network: ^network} = claims} -> {:ok, claims}
      _ -> {:error, 403, "invalid_link", "This link is not valid or has expired"}
    end
  end

  # Somebody removed since the link was made gets nothing.
  defp member(claims) do
    with {:ok, %{actor: %{id: actor}}} <-
           ResolveMember.run(%{user_id: claims.user_id, network: claims.network}),
         true <- actor == claims.actor,
         {:ok, config, _status} <- Composition.load_config(claims.network) do
      {:ok, Composition.deps(claims.network, config, caller: %{actor: actor}), actor}
    else
      _ -> {:error, 403, "invalid_link", "This link is not valid or has expired"}
    end
  end

  defp used(deps, request_id) do
    case deps.idempotency.get(deps.scope, "custody_deposit:" <> request_id) do
      nil -> nil
      previous -> {:used, previous}
    end
  end

  # A link made before the maximum went down: refused before a byte is read.
  defp within_maximum(size) do
    max = CustodyLimits.max_bytes()

    if size <= max,
      do: :ok,
      else: {:error, 413, "file_too_large", "This server keeps files of at most #{max} bytes"}
  end

  defp body(conn, size) do
    case read_body(conn, length: size, read_length: 1_000_000, read_timeout: 60_000) do
      {:ok, bytes, conn} when byte_size(bytes) == size -> {:ok, bytes, conn}
      _ -> {:error, 400, "size_mismatch", "The body is not the #{size} bytes announced"}
    end
  end

  defp announced(bytes, claims) do
    actual = "sha256:" <> Base.encode16(:crypto.hash(:sha256, bytes), case: :lower)

    if actual == claims.sha256,
      do: :ok,
      else: {:error, 400, "hash_mismatch", "The content does not have the sha256 announced"}
  end

  defp json(conn, status, body) do
    conn |> put_resp_content_type("application/json") |> send_resp(status, JSON.encode!(body))
  end

  defp error(conn, status, code, message),
    do: json(conn, status, %{error: %{code: code, message: message}})
end
