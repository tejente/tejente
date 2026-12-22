defmodule Tejente.Knowledge.Test.S3Stub do
  @moduledoc """
  A server that answers the requests of `S3` in memory and can be told to fail, for what a real server
  cannot be made to do on demand. It refuses a request whose headers, path or query do not match its
  signature as they arrive (403), which is all it checks: it proves nothing about compatibility with a real
  server, which the shared suite does against SeaweedFS.
  """
  alias Tejente.Knowledge.Shared.Infrastructure.S3
  alias Tejente.Knowledge.Shared.Infrastructure.S3.Signature

  @doc "Starts a stub linked to the test and answers its configuration."
  def start(changes \\ []) do
    {:ok, agent} = Agent.start_link(fn -> %{objects: %{}, uploads: %{}, log: [], fail: nil} end)
    {:ok, listen} = :gen_tcp.listen(0, [:binary, active: false, ip: {127, 0, 0, 1}])
    {:ok, port} = :inet.port(listen)

    config =
      struct!(
        %S3.Config{
          endpoint: "http://127.0.0.1:#{port}",
          bucket: "stub",
          region: "us-east-1",
          access_key: "stub-access",
          secret_key: "stub-secret",
          part_bytes: 5 * 1024 * 1024,
          retry_delay: 1
        },
        changes
      )

    spawn_link(fn -> accept(listen, {agent, config}) end)
    %{config: config, agent: agent}
  end

  @doc "`fun.(method, query)` answering a status makes that request fail with it."
  def fail(%{agent: agent}, fun), do: Agent.update(agent, &%{&1 | fail: fun})
  def objects(%{agent: agent}), do: Agent.get(agent, &Map.keys(&1.objects))
  def uploads(%{agent: agent}), do: Agent.get(agent, &Map.keys(&1.uploads))
  def log(%{agent: agent}), do: Agent.get(agent, &Enum.reverse(&1.log))

  defp accept(listen, stub) do
    case :gen_tcp.accept(listen) do
      {:ok, socket} ->
        pid = spawn(fn -> receive(do: (:go -> serve(socket, stub))) end)
        :ok = :gen_tcp.controlling_process(socket, pid)
        send(pid, :go)
        accept(listen, stub)

      _ ->
        :ok
    end
  end

  defp serve(socket, {agent, config} = stub) do
    :ok = :inet.setopts(socket, packet: :http_bin)

    case :gen_tcp.recv(socket, 0) do
      {:ok, {:http_request, method, {:abs_path, target}, _}} ->
        headers = headers(socket, %{})
        :ok = :inet.setopts(socket, packet: :raw)
        length = String.to_integer(headers["content-length"] || "0")
        body = if length > 0, do: recv!(socket, length), else: ""

        {status, extra, answer} =
          if signed?(config, to_string(method), target, headers, body),
            do: handle(agent, to_string(method), target, headers, body),
            else: {403, [], "<Error><Code>SignatureDoesNotMatch</Code></Error>"}

        head =
          if method == :HEAD,
            do: [],
            else: ["content-length: #{byte_size(answer)}\r\n"]

        :gen_tcp.send(socket, ["HTTP/1.1 #{status} X\r\n", extra, head, "\r\n", answer])
        serve(socket, stub)

      _ ->
        :gen_tcp.close(socket)
    end
  end

  defp recv!(socket, length) do
    {:ok, body} = :gen_tcp.recv(socket, length)
    body
  end

  defp headers(socket, acc) do
    case :gen_tcp.recv(socket, 0) do
      {:ok, {:http_header, _, name, _, value}} ->
        headers(socket, Map.put(acc, name |> to_string() |> String.downcase(), value))

      {:ok, :http_eoh} ->
        acc
    end
  end

  defp signed?(config, method, target, headers, body) do
    uri = URI.parse(target)

    with %{"authorization" => sent, "x-amz-date" => date} <- headers,
         [names] <- Regex.run(~r/SignedHeaders=([^,]+)/, sent, capture: :all_but_first),
         {:ok, at, 0} <- DateTime.from_iso8601(date, :basic),
         true <- headers["x-amz-content-sha256"] == Signature.hash(body) do
      sent ==
        Signature.authorization(
          config,
          method,
          URI.decode(uri.path),
          Enum.to_list(URI.query_decoder(uri.query || "", :rfc3986)),
          for(name <- String.split(names, ";"), do: {name, headers[name] || ""}),
          headers["x-amz-content-sha256"],
          at
        )
    else
      _ -> false
    end
  end

  defp handle(agent, method, target, headers, body) do
    uri = URI.parse(target)
    query = URI.decode_query(uri.query || "")
    key = uri.path |> URI.decode() |> String.split("/", parts: 3) |> Enum.at(2, "")

    Agent.get_and_update(agent, fn state ->
      state = %{state | log: [{method, query} | state.log]}

      case state.fail && state.fail.(method, query) do
        nil -> answer(state, method, key, query, headers, body)
        status -> {{status, [], "<Error><Code>InternalError</Code></Error>"}, state}
      end
    end)
  end

  defp answer(state, "POST", key, %{"uploads" => _}, _headers, _body) do
    id = "up#{map_size(state.uploads) + 1}-#{System.unique_integer([:positive])}"

    {{200, [], "<R><UploadId>#{id}</UploadId></R>"},
     put_in(state.uploads[id], %{key: key, parts: %{}})}
  end

  defp answer(state, "PUT", _key, %{"uploadId" => id, "partNumber" => number}, _headers, body) do
    state = put_in(state.uploads[id].parts[String.to_integer(number)], body)
    {{200, ["etag: \"#{number}\"\r\n"], ""}, state}
  end

  defp answer(state, "POST", key, %{"uploadId" => id}, _headers, _body) do
    {upload, uploads} = Map.pop(state.uploads, id)
    content = upload.parts |> Enum.sort() |> Enum.map(&elem(&1, 1)) |> IO.iodata_to_binary()

    {{200, [], "<R/>"},
     %{state | uploads: uploads, objects: Map.put(state.objects, key, content)}}
  end

  defp answer(state, "DELETE", _key, %{"uploadId" => id}, _headers, _body),
    do: {{204, [], ""}, %{state | uploads: Map.delete(state.uploads, id)}}

  defp answer(state, "DELETE", key, _query, _headers, _body),
    do: {{204, [], ""}, %{state | objects: Map.delete(state.objects, key)}}

  defp answer(state, "PUT", "", _query, _headers, _body), do: {{200, [], ""}, state}

  defp answer(state, "PUT", key, _query, _headers, body),
    do: {{200, [], ""}, put_in(state.objects[key], body)}

  defp answer(state, "GET", "", %{"uploads" => _, "prefix" => prefix}, _headers, _body) do
    keys = for {_, %{key: key}} <- state.uploads, String.starts_with?(key, prefix), do: key
    {{200, [], listing(keys)}, state}
  end

  defp answer(state, "GET", "", %{"prefix" => prefix}, _headers, _body) do
    keys = for key <- Map.keys(state.objects), String.starts_with?(key, prefix), do: key
    {{200, [], listing(keys)}, state}
  end

  defp answer(state, "GET", key, _query, headers, _body) do
    case {state.objects[key], headers["range"]} do
      {nil, _} ->
        {{404, [], "<Error><Code>NoSuchKey</Code></Error>"}, state}

      {content, nil} ->
        {{200, [], content}, state}

      {content, "bytes=" <> range} ->
        [first, last] = range |> String.split("-") |> Enum.map(&String.to_integer/1)
        total = byte_size(content)
        last = min(last, total - 1)
        part = binary_part(content, first, last - first + 1)
        {{206, ["content-range: bytes #{first}-#{last}/#{total}\r\n"], part}, state}
    end
  end

  defp listing(keys), do: "<R>" <> Enum.map_join(keys, &"<Key>#{&1}</Key>") <> "</R>"
end
