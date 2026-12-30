defmodule Tejente.Knowledge.Shared.Infrastructure.S3 do
  @moduledoc """
  The few S3 operations the vault needs (AD7), over `:httpc` like the other HTTP of the core, so there is
  no dependency to add: put, ranged get, delete, multipart upload and, for the tests and whoever looks
  after a bucket, listing and creating it. TLS is verified against the system store and no redirect is
  followed (a redirect would send the signature somewhere else).

  A request that did not get through, a 429 or a server error is tried again, three times in all: every
  operation here can be repeated. An error names the status and the S3 code, never a header or a
  credential: `{:s3, status, code}` or `{:transport, reason}`.
  """
  alias Tejente.Knowledge.Shared.Infrastructure.Http
  alias Tejente.Knowledge.Shared.Infrastructure.S3.{Config, Signature}
  alias Tejente.Shared.ReadGroup

  @attempts 3
  @timeout 120_000
  @connect_timeout 10_000
  # what is read of a file at a time when it is sent
  @read 262_144

  @type error :: {:s3, non_neg_integer(), String.t() | nil} | {:transport, atom()}

  @spec put(Config.t(), String.t(), binary()) :: :ok | {:error, error()}
  def put(config, key, body) do
    with {:ok, _, _, _} <- request(config, :put, key, [], [], body), do: :ok
  end

  @doc "Puts the file at `path` as an object, read a piece at a time and never whole (AD9)."
  @spec put_file(Config.t(), String.t(), Path.t()) :: :ok | {:error, error()}
  def put_file(config, key, path) do
    # opened here, and not raw, so the process of the client can read it too, and a file removed meanwhile
    # is still there to be sent
    case :file.open(path, [:read, :binary]) do
      {:ok, io} ->
        try do
          put_open(config, key, io)
        after
          _ = :file.close(io)
        end

      {:error, reason} ->
        {:error, {:transport, reason}}
    end
  end

  defp put_open(config, key, io) do
    with {:ok, size, hash} <- digest(io, :crypto.hash_init(:sha256), 0),
         {:ok, _, _, _} <- request(config, :put, key, [], [], {:file, io, size, hash}),
         do: :ok
  end

  defp digest(io, hash, size) do
    case :file.pread(io, size, @read) do
      {:ok, data} -> digest(io, :crypto.hash_update(hash, data), size + byte_size(data))
      :eof -> {:ok, size, Base.encode16(:crypto.hash_final(hash), case: :lower)}
      {:error, reason} -> {:error, {:transport, reason}}
    end
  end

  @doc "An object, or the bytes `first..last` of it. `headers` are lower case."
  @spec get(Config.t(), String.t(), Range.t() | nil) ::
          {:ok, 200 | 206, %{String.t() => String.t()}, binary()} | {:error, error()}
  def get(config, key, range \\ nil) do
    headers = if range, do: [{"range", "bytes=#{range.first}-#{range.last}"}], else: []
    request(config, :get, key, [], headers, "")
  end

  @doc "Removes an object. Removing one that is not there is `:ok`."
  @spec delete(Config.t(), String.t()) :: :ok | {:error, error()}
  def delete(config, key), do: gone(request(config, :delete, key, [], [], ""))

  @spec create_multipart(Config.t(), String.t()) :: {:ok, String.t()} | {:error, error()}
  def create_multipart(config, key) do
    with {:ok, status, _, body} <- request(config, :post, key, [{"uploads", ""}], [], "") do
      case tag(body, "UploadId") do
        nil -> {:error, {:s3, status, nil}}
        id -> {:ok, id}
      end
    end
  end

  @spec upload_part(Config.t(), String.t(), String.t(), pos_integer(), binary()) ::
          {:ok, String.t()} | {:error, error()}
  def upload_part(config, key, upload, number, body) do
    query = [{"partNumber", Integer.to_string(number)}, {"uploadId", upload}]

    with {:ok, status, headers, _} <- request(config, :put, key, query, [], body) do
      case headers["etag"] do
        nil -> {:error, {:s3, status, nil}}
        etag -> {:ok, etag}
      end
    end
  end

  @spec complete_multipart(Config.t(), String.t(), String.t(), [{pos_integer(), String.t()}]) ::
          :ok | {:error, error()}
  def complete_multipart(config, key, upload, parts) do
    xml = [
      "<CompleteMultipartUpload>",
      for {number, etag} <- parts do
        [
          "<Part><PartNumber>",
          Integer.to_string(number),
          "</PartNumber><ETag>",
          escape(etag),
          "</ETag></Part>"
        ]
      end,
      "</CompleteMultipartUpload>"
    ]

    body = IO.iodata_to_binary(xml)

    # S3 answers 200 and may still say it failed, in the body
    with {:ok, status, _, answer} <-
           request(config, :post, key, [{"uploadId", upload}], [], body) do
      if String.contains?(answer, "<Error>"),
        do: {:error, {:s3, status, tag(answer, "Code")}},
        else: :ok
    end
  end

  @spec abort_multipart(Config.t(), String.t(), String.t()) :: :ok | {:error, error()}
  def abort_multipart(config, key, upload),
    do: gone(request(config, :delete, key, [{"uploadId", upload}], [], ""))

  @doc "The keys under `prefix`."
  @spec list(Config.t(), String.t()) :: {:ok, [String.t()]} | {:error, error()}
  def list(config, prefix), do: list(config, prefix, nil, [])

  defp list(config, prefix, token, acc) do
    query = [{"list-type", "2"}, {"prefix", prefix}]
    query = if token, do: [{"continuation-token", token} | query], else: query

    with {:ok, _, _, body} <- request(config, :get, "", query, [], "") do
      acc = acc ++ tags(body, "Key")

      case tag(body, "NextContinuationToken") do
        nil -> {:ok, acc}
        next -> list(config, prefix, next, acc)
      end
    end
  end

  @doc "The keys under `prefix` with a multipart upload that was neither completed nor aborted."
  @spec list_multipart(Config.t(), String.t()) :: {:ok, [String.t()]} | {:error, error()}
  def list_multipart(config, prefix) do
    query = [{"uploads", ""}, {"prefix", prefix}]

    with {:ok, _, _, body} <- request(config, :get, "", query, [], ""),
         do: {:ok, tags(body, "Key")}
  end

  @doc "Creates the bucket; one that is already there is `:ok`."
  @spec create_bucket(Config.t()) :: :ok | {:error, error()}
  def create_bucket(config) do
    case request(config, :put, "", [], [], "") do
      {:ok, _, _, _} -> :ok
      {:error, {:s3, 409, _}} -> :ok
      error -> error
    end
  end

  defp gone({:ok, _, _, _}), do: :ok
  defp gone({:error, {:s3, 404, _}}), do: :ok
  defp gone(error), do: error

  # -- the request --------------------------------------------------------------------

  defp request(config, method, key, query, headers, body, attempt \\ 1) do
    ReadGroup.external!("the vault (S3)")

    case send_once(config, method, key, query, headers, body) do
      {:ok, status, response_headers, response} when status in 200..299 ->
        {:ok, status, response_headers, response}

      result ->
        if attempt < @attempts and retry?(result) do
          Process.sleep(config.retry_delay * attempt)
          request(config, method, key, query, headers, body, attempt + 1)
        else
          error(result)
        end
    end
  end

  defp retry?({:ok, status, _, _}), do: status == 429 or status >= 500
  defp retry?({:error, _}), do: true

  defp error({:ok, status, _, body}), do: {:error, {:s3, status, tag(body, "Code")}}
  defp error({:error, reason}), do: {:error, {:transport, reason}}

  defp send_once(config, method, key, query, headers, body) do
    {scheme, host, path} = address(config, key)
    at = DateTime.utc_now()
    payload = payload_hash(body)

    signed = [
      {"host", host},
      {"x-amz-content-sha256", payload},
      {"x-amz-date", Signature.timestamp(at)}
      | headers
    ]

    method_name = method |> Atom.to_string() |> String.upcase()

    authorization =
      Signature.authorization(config, method_name, path, query, signed, payload, at)

    headers =
      for {name, value} <- [{"authorization", authorization} | signed],
          do: {String.to_charlist(name), String.to_charlist(value)}

    url = scheme <> "://" <> host <> Signature.encode_path(path)
    url = if query == [], do: url, else: url <> "?" <> Signature.encode_query(query)
    url = String.to_charlist(url)

    request =
      if method in [:put, :post],
        do: with_body(url, headers, body),
        else: {url, headers}

    options = [
      timeout: timeout(body),
      connect_timeout: @connect_timeout,
      autoredirect: false,
      ssl: Http.ssl_options()
    ]

    case send_request(config, method, request, options) do
      {:ok, {{_, status, _}, response_headers, response}} ->
        {:ok, status, Map.new(response_headers, fn {k, v} -> {to_string(k), to_string(v)} end),
         response}

      {:error, reason} ->
        {:error, transport(reason)}
    end
  end

  defp payload_hash({:file, _, _, hash}), do: hash
  defp payload_hash(body), do: Signature.hash(body)

  # a file goes as `:httpc` asks for it, from the offset it says, so it can be sent again
  defp with_body(url, headers, {:file, io, size, _}) do
    headers = [{~c"content-length", Integer.to_charlist(size)} | headers]
    {url, headers, ~c"application/octet-stream", {&piece(io, &1), 0}}
  end

  defp with_body(url, headers, body), do: {url, headers, ~c"application/octet-stream", body}

  # A read that fails ends the body short, and the request times out. It must not raise: it runs in the
  # process of the client, whose crash report would carry the request with its signature.
  defp piece(io, offset) do
    case :file.pread(io, offset, @read) do
      {:ok, data} -> {:ok, data, offset + byte_size(data)}
      _ -> :eof
    end
  end

  # a large part gets the time it takes at 200 kB a second
  defp timeout({:file, _, size, _}), do: max(@timeout, div(size, 200))
  defp timeout(_), do: @timeout

  # the client can also exit (its manager is down or slow) or raise, and what it says then carries the
  # request with its signature: none of it goes further
  defp send_request(config, method, request, options) do
    config.request.(method, request, options, body_format: :binary)
  catch
    :exit, _ -> {:error, :client_exit}
    _, _ -> {:error, :client_error}
  end

  # only the name of what went wrong: the whole reason of `:httpc` may carry the request
  defp transport({:failed_connect, _}), do: :failed_connect
  defp transport(reason) when is_atom(reason), do: reason
  defp transport(_), do: :request_failed

  defp address(%Config{} = config, key) do
    uri = URI.parse(config.endpoint)

    host =
      if uri.port == URI.default_port(uri.scheme), do: uri.host, else: "#{uri.host}:#{uri.port}"

    if config.path_style,
      do: {uri.scheme, host, "/" <> config.bucket <> if(key == "", do: "", else: "/" <> key)},
      else: {uri.scheme, config.bucket <> "." <> host, "/" <> key}
  end

  # -- the little XML S3 answers ------------------------------------------------------

  defp tag(body, name), do: body |> tags(name) |> List.first()

  defp tags(body, name) do
    ~r{<#{name}>([^<]*)</#{name}>}
    |> Regex.scan(body, capture: :all_but_first)
    |> Enum.map(fn [value] -> unescape(value) end)
  end

  defp escape(text),
    do:
      text
      |> String.replace("&", "&amp;")
      |> String.replace("<", "&lt;")
      |> String.replace(">", "&gt;")
      |> String.replace("\"", "&quot;")

  defp unescape(text),
    do:
      text
      |> String.replace("&quot;", "\"")
      |> String.replace("&#34;", "\"")
      |> String.replace("&apos;", "'")
      |> String.replace("&lt;", "<")
      |> String.replace("&gt;", ">")
      |> String.replace("&amp;", "&")
end
