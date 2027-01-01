defmodule TejenteWeb.CustodyPlug do
  @moduledoc """
  `PUT /n/:network/uploads/:token` and `GET /n/:network/downloads/:token` (CU6, CU13): the bytes
  of a document, outside the MCP call. It runs before the body parsers, so an upload is read as
  it is. A download is always an attachment of unknown type: a stored file is never rendered, and it is
  streamed (CU21).

  A file above the part size goes in parts (CU18, ADR-092): `PUT /n/:network/uploads/:token/parts/:number`
  for each part and `POST /n/:network/uploads/:token/complete`. Those links are checked more than the others
  each time they are used: the person, the key, the permission and the area (CU24). A part, a completion
  and the download of a large file take a place of `TransferGate` (CU22).
  """
  @behaviour Plug

  import Plug.Conn

  alias Tejente.Knowledge.Documents.Application.{CompleteUpload, Deposit, GetDocument}
  alias Tejente.Knowledge.Shared.Application.{Permissions, Storage, VaultRead, VaultStore}
  alias Tejente.Knowledge.Shared.Domain.{DomainError, VaultReadError}
  alias Tejente.Networks.Memberships.Application.ResolveMember
  alias Tejente.Shared.Authorization
  alias TejenteWeb.{Composition, CustodyLimits, Listen, SignedLinks, TransferGate}
  alias TejenteWeb.Mcp.ToolKit

  @write Permissions.fetch!("knowledge.document.write")
  # what is read of a part at a time
  @read_length 1_000_000
  # parts wait this long after their link ends, as the vault sweeps them (seconds)
  @grace 600

  @impl true
  def init(opts), do: opts

  @impl true
  def call(%{method: "PUT", path_info: ["n", network, "uploads", token]} = conn, _opts),
    do: conn |> upload(network, token) |> halt()

  def call(%{method: "GET", path_info: ["n", network, "downloads", token]} = conn, _opts),
    do: conn |> download(network, token) |> halt()

  def call(
        %{method: "PUT", path_info: ["n", network, "uploads", token, "parts", number]} = conn,
        _opts
      ),
      do: conn |> part(network, token, number) |> halt()

  def call(
        %{method: "POST", path_info: ["n", network, "uploads", token, "complete"]} = conn,
        _opts
      ),
      do: conn |> complete(network, token) |> halt()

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
        {:error, %{code: :storage_full} = error} -> refused(conn, error)
        {:error, error} -> error(conn, 422, to_string(error.code), error.message)
      end
    else
      {:used, _} -> error(conn, 409, "link_used", "This upload link was already used")
      {:error, status, code, message} -> error(conn, status, code, message)
    end
  end

  defp download(conn, network, token) do
    with {:ok, claims} <- claims(:download, network, token),
         {:ok, deps, actor} <- member(claims) do
      serve(conn, deps, actor, claims)
    else
      {:error, status, code, message} -> error(conn, status, code, message)
    end
  end

  # Only a file above the part size is a large transfer; links made before did not say its size.
  defp serve(conn, deps, actor, claims) do
    if (claims[:size] || 0) > CustodyLimits.chunk_bytes(),
      do: gated(conn, fn -> stream_download(conn, deps, actor, claims) end),
      else: stream_download(conn, deps, actor, claims)
  end

  defp stream_download(conn, deps, actor, claims) do
    case GetDocument.run(
           deps,
           actor,
           Map.take(claims, [:document_id, :version]),
           claims |> Map.take([:key, :key_id]) |> Map.put(:content, :stream)
         ) do
      {:ok, got} -> send_stream(conn, deps.scope, got.name, got.stream)
      {:error, error} -> error(conn, 404, to_string(error.code), error.message)
    end
  end

  @doc """
  Streams `%{name, size, stream}` as a download, with the headers and the care of any stored file: a large one
  takes a place of `TransferGate` (CU22).
  """
  def send_download(conn, scope, %{name: name, size: size, stream: stream} = file) do
    granted = Map.get(file, :granted, fn -> :ok end)
    send = fn -> send_stream(conn, scope, name, stream, granted) end

    cond do
      # a HEAD takes nothing: no content is read for it and nothing is a download
      conn.private[:head_request] -> conn |> download_headers(name) |> send_resp(200, "")
      size > CustodyLimits.chunk_bytes() -> gated(conn, send)
      true -> send.()
    end
  end

  @doc "Sends bytes as a download."
  def send_file_body(conn, name, bytes) do
    conn
    |> download_headers(name)
    |> send_resp(200, bytes)
  end

  defp download_headers(conn, name) do
    conn
    |> put_resp_header("content-type", "application/octet-stream")
    |> put_resp_header("x-content-type-options", "nosniff")
    |> put_resp_header("cache-control", "no-store")
    |> put_resp_header(
      "content-disposition",
      "attachment; filename*=UTF-8''" <> URI.encode(name, &URI.char_unreserved?/1)
    )
  end

  # The first block is opened before the headers go, so a file that cannot be opened is an error and not half a
  # file; a failure after that cuts the response.
  defp send_stream(conn, scope, name, stream, granted \\ fn -> :ok end) do
    case first(scope, stream) do
      {:ok, first, rest} ->
        :ok = granted.()
        conn = conn |> download_headers(name) |> send_chunked(200)

        case chunk(conn, first) do
          {:ok, conn} -> pump(conn, rest)
          {:error, _closed} -> rest.({:halt, nil}) && conn
        end

      :error ->
        error(
          conn,
          409,
          "content_unavailable",
          "The stored file cannot be read now: try again in a moment"
        )
    end
  end

  defp first(scope, stream) do
    case Enumerable.reduce(stream, {:cont, nil}, fn piece, _ -> {:suspend, piece} end) do
      {:suspended, piece, rest} -> {:ok, piece, rest}
      {:done, _} -> {:ok, "", fn _ -> {:done, nil} end}
    end
  rescue
    error in VaultReadError ->
      VaultRead.failed(scope, error)
      :error
  end

  defp pump(conn, rest) do
    case rest.({:cont, nil}) do
      {:suspended, piece, rest} ->
        case chunk(conn, piece) do
          {:ok, conn} -> pump(conn, rest)
          {:error, _closed} -> rest.({:halt, nil}) && conn
        end

      {:done, _} ->
        conn

      {:halted, _} ->
        conn
    end
  end

  # -- parts (CU18, CU19) -----------------------------------------------------------------

  defp part(conn, network, token, number) do
    with {:ok, claims} <- claims(:chunked, network, token),
         {:ok, n} <- part_number(number, claims),
         {:ok, deps, _actor} <- standing(claims),
         nil <- used(deps, "upload:" <> claims.nonce),
         expected = CompleteUpload.part_size(claims.size, claims.part_size, n),
         :ok <- announced_length(conn, expected) do
      gated(conn, fn -> receive_part(conn, deps, claims, n, expected) end)
    else
      {:used, _} -> error(conn, 409, "link_used", "This file was already completed")
      {:error, status, code, message} -> error(conn, status, code, message)
    end
  end

  defp part_number(number, claims) do
    case Integer.parse(number) do
      {n, ""} when n >= 1 and n <= claims.parts -> {:ok, n}
      _ -> {:error, 404, "not_found", "This file has parts 1 to #{claims.parts}"}
    end
  end

  # A Content-Length that is not the part is refused before a byte is read; without one, the body is counted.
  defp announced_length(conn, expected) do
    case get_req_header(conn, "content-length") do
      [value] ->
        if value == Integer.to_string(expected), do: :ok, else: size_mismatch(expected)

      _ ->
        :ok
    end
  end

  defp size_mismatch(expected),
    do: {:error, 400, "size_mismatch", "The body is not the #{expected} bytes of this part"}

  defp receive_part(conn, deps, claims, n, expected) do
    # TN12: the network may be deleted while the part is written. Nothing of it stays: looked at before the
    # answer is sent, or, when the request raises and this connection sends none (a sender that goes away),
    # as it raises
    conn = register_before_send(conn, &purged_if_deleted(&1, deps))

    try do
      open_part(conn, deps, claims, n, expected)
    catch
      kind, reason ->
        _ = VaultStore.purge_if_deleted(deps)
        :erlang.raise(kind, reason, __STACKTRACE__)
    end
  end

  defp open_part(conn, deps, claims, n, expected) do
    vault = deps.vault
    _ = vault.stage_sweep(deps.scope, DateTime.add(DateTime.utc_now(), -stage_seconds()))

    # its bytes are noted before one is read (OR10). A part that fails keeps its place until it is sent again or its
    # upload ends: the vault may still have the one sent before
    with :ok <- Storage.part(deps, claims.nonce, n, expected),
         {:ok, handle} <- vault.stage_open(deps.scope, claims.nonce, n) do
      :ok = bind(deps, claims)
      pour(conn, %{vault: vault, number: n, expected: expected}, handle, 0)
    else
      {:error, %DomainError{} = error} ->
        conn |> put_resp_header("connection", "close") |> refused(error)

      # TN13: deleted since the link was checked
      {:error, :upload_expired} ->
        error(conn, 404, "not_found", "The network of this link does not exist")

      {:error, reason} ->
        storage_error(conn, reason)
    end
  end

  defp purged_if_deleted(conn, deps) do
    _ = VaultStore.purge_if_deleted(deps)
    conn
  end

  # the parts of a new version of a document go with it when it is retired
  defp bind(deps, %{cmd: %{document_id: id}} = claims) when is_binary(id),
    do: deps.vault.stage_bind(deps.scope, claims.nonce, id)

  defp bind(_deps, _claims), do: :ok

  defp stage_seconds, do: SignedLinks.age(:chunked) + @grace

  # The part is counted as it is read: more than it should have stops the reading at once, and nothing of a part
  # of the wrong size replaces one that was right.
  defp pour(conn, part, handle, got) do
    case read_body(conn, length: @read_length, read_length: @read_length, read_timeout: 60_000) do
      {status, data, conn} when status in [:ok, :more] ->
        write(conn, part, handle, got + byte_size(data), status, data)

      _ ->
        part.vault.stage_abort(handle)
        error(conn, 400, "size_mismatch", "The body of the part was not received")
    end
  end

  defp write(conn, part, handle, got, _status, _data) when got > part.expected do
    part.vault.stage_abort(handle)
    refuse_size(conn, part.expected)
  end

  defp write(conn, part, handle, got, status, data) do
    case part.vault.stage_write(handle, data) do
      {:ok, handle} when status == :more -> pour(conn, part, handle, got)
      {:ok, handle} -> close_part(conn, part, handle, got)
      {:error, reason} -> abort_part(conn, part, handle, reason)
    end
  end

  defp close_part(conn, part, handle, got) when got == part.expected do
    case part.vault.stage_close(handle) do
      {:ok, info} ->
        json(conn, 200, %{part: part.number, size: info.size, sha256: "sha256:" <> info.sha256})

      {:error, reason} ->
        storage_error(conn, reason)
    end
  end

  defp close_part(conn, part, handle, _got) do
    part.vault.stage_abort(handle)
    refuse_size(conn, part.expected)
  end

  defp abort_part(conn, part, handle, reason) do
    part.vault.stage_abort(handle)
    storage_error(conn, reason)
  end

  defp refuse_size(conn, expected) do
    {:error, 400, code, message} = size_mismatch(expected)
    conn |> put_resp_header("connection", "close") |> error(400, code, message)
  end

  defp storage_error(conn, :no_space),
    do: error(conn, 507, "insufficient_storage", "The server has no room to keep this file now")

  defp storage_error(conn, _other),
    do:
      error(
        conn,
        503,
        "vault_unavailable",
        "This server cannot keep files now: try again in a moment"
      )

  # -- completing ----------------------------------------------------------------------

  defp complete(conn, network, token) do
    with {:ok, claims} <- claims(:chunked, network, token),
         {:ok, deps, actor} <- standing(claims) do
      request_id = "upload:" <> claims.nonce

      case used(deps, request_id) do
        {:used, previous} -> json(conn, 200, ToolKit.output(previous))
        nil -> complete_once(conn, deps, actor, claims, request_id)
      end
    else
      {:error, status, code, message} -> error(conn, status, code, message)
    end
  end

  # One completion of an upload at a time, and one of the places of large transfers. The gate answers at once
  # for this server; the claim of `CompleteUpload` holds across servers (CU31).
  defp complete_once(conn, deps, actor, claims, request_id) do
    result =
      TransferGate.exclusive({:completing, claims.nonce}, fn ->
        gated(conn, fn -> finish(conn, deps, actor, claims, request_id) end)
      end)

    case result do
      :busy ->
        error(conn, 409, "completing", "This file is being completed: ask again in a moment")

      conn ->
        conn
    end
  end

  defp finish(conn, deps, actor, claims, request_id) do
    cmd =
      claims.cmd
      |> Map.drop([:size, :sha256])
      |> Map.merge(%{
        request_id: request_id,
        upload: claims.nonce,
        size: claims.size,
        sha256: claims.sha256,
        part_size: claims.part_size
      })

    case CompleteUpload.run(deps, actor, cmd, Map.take(claims, [:key, :key_id])) do
      {:ok, result} -> json(conn, 201, ToolKit.output(result))
      {:error, error} -> refused(conn, error)
    end
  end

  @statuses %{
    parts_missing: 409,
    part_size_mismatch: 400,
    hash_mismatch: 400,
    file_too_large: 413,
    insufficient_storage: 507,
    storage_full: 507,
    content_unavailable: 409,
    completing: 409,
    vault_unavailable: 503
  }

  defp refused(conn, error),
    do: error(conn, Map.get(@statuses, error.code, 422), to_string(error.code), error.message)

  # What a link of parts checks every time it is used (CU24), beyond what the others do: the person is still a
  # member, the key behind it is alive and may still write documents, and the area still takes the file, in size
  # too.
  defp standing(claims) do
    with :ok <- within_maximum(claims.size),
         {:ok, deps, actor} <- member(claims),
         {:ok, key} <- key(claims),
         :ok <- allowed(key),
         :ok <- area(deps, actor, claims) do
      {:ok, deps, actor}
    end
  end

  defp key(claims) do
    case Listen.key(claims.key_id, claims.user_id, claims.network) do
      {:ok, key} -> {:ok, key}
      _ -> {:error, 403, "invalid_link", "This link is not valid or has expired"}
    end
  end

  defp allowed(key) do
    if Authorization.allowed?(key, @write),
      do: :ok,
      else: {:error, 403, "forbidden", "The key behind this link may no longer write documents"}
  end

  defp area(deps, actor, claims) do
    file =
      claims.cmd
      |> Map.merge(Map.take(claims, [:size, :sha256]))
      |> Map.put(:upload, claims.nonce)

    case Deposit.prepare(deps, actor, file) do
      {:ok, _} ->
        :ok

      {:error, error} ->
        {:error, Map.get(@statuses, error.code, 403), to_string(error.code), error.message}
    end
  end

  # No place: the answer is "busy", and nothing was read or recorded.
  defp gated(conn, fun) do
    case TransferGate.run(fun) do
      :busy ->
        conn
        |> put_resp_header("retry-after", "5")
        |> put_resp_header("connection", "close")
        |> error(
          503,
          "busy",
          "The server is busy with other transfers: retry in a few seconds"
        )

      conn ->
        conn
    end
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
