defmodule Tejente.Knowledge.ExternalSystems.Infrastructure.HttpSender do
  @moduledoc """
  Sends a signed message to a system (ADR-141). Whoever administers a network writes the address, so it may
  only reach the public internet: `https`, and only when every address of the name is public. The name is
  resolved here, once, the connection goes to the address that was checked and the certificate is verified for
  the name. No redirect is followed, the whole delivery takes at most 10 seconds and only the status line of
  the answer is read. Nothing of the address or of the answer is logged.

  `config :tejente_knowledge, #{inspect(__MODULE__)}, allow_private:` (`TEJENTE_WEBHOOK_ALLOW_PRIVATE`) lifts
  both limits. Tests give `lookup:`, `connect:`, `cacerts:` and `timeout:`.

  `:httpc` cannot connect to one address and verify another name without resolving again, so the request is
  written here: one `POST`, one status line.
  """
  @behaviour Tejente.Knowledge.ExternalSystems.Domain.Sender

  alias Tejente.Knowledge.ExternalSystems.Domain.{Endpoint, Message, Signature}
  alias Tejente.Knowledge.Shared.Infrastructure.Http
  alias Tejente.Shared.PublicAddress
  alias Tejente.Shared.ReadGroup

  @timeout 10_000
  @max_answer 16_384

  @impl true
  def accepts?(_scope, url),
    do: match?({:ok, _}, target(url, Keyword.get(config(), :allow_private) == true))

  @impl true
  def deliver(scope, %Message{} = message), do: deliver(scope, message, config())

  @doc false
  def deliver(_scope, %Message{} = message, opts) do
    ReadGroup.external!("a webhook")

    timeout = Keyword.get(opts, :timeout, @timeout)
    deadline = now() + timeout
    task = Task.async(fn -> safely(fn -> post(message, opts, deadline) end) end)

    case Task.yield(task, timeout) || Task.shutdown(task, :brutal_kill) do
      {:ok, result} -> result
      nil -> {:error, :timeout}
    end
  end

  # what a crash says may hold the address
  defp safely(fun) do
    fun.()
  rescue
    _ -> {:error, :failed}
  catch
    _, _ -> {:error, :failed}
  end

  defp post(message, opts, deadline) do
    allow? = Keyword.get(opts, :allow_private) == true

    with {:ok, uri} <- target(message.url, allow?),
         {:ok, address} <- resolve(uri.host, allow?, opts, deadline),
         {:ok, {transport, socket}} <- connect(uri, address, opts, deadline) do
      try do
        case transport.send(socket, request(uri, message)) do
          :ok -> status(transport, socket, "", deadline)
          {:error, reason} -> {:error, failure(reason)}
        end
      after
        transport.close(socket)
      end
    end
  end

  defp target(url, allow?) do
    case URI.new(url) do
      {:ok, %URI{scheme: "https"} = uri} -> {:ok, uri}
      {:ok, %URI{scheme: "http"} = uri} when allow? -> {:ok, uri}
      _ -> {:error, :insecure}
    end
  end

  defp resolve(host, allow?, opts, deadline) do
    lookup = Keyword.get(opts, :lookup) || (&:inet.getaddrs(&1, &2, left(deadline)))
    name = String.to_charlist(host)

    addresses =
      case :inet.parse_address(name) do
        {:ok, address} -> [address]
        {:error, _} -> Enum.flat_map([:inet, :inet6], &found(lookup.(name, &1)))
      end

    cond do
      addresses == [] ->
        {:error, :unresolved}

      allow? or Enum.all?(addresses, &PublicAddress.public?/1) ->
        {:ok, Enum.find(addresses, hd(addresses), &(tuple_size(&1) == 4))}

      true ->
        {:error, :refused_address}
    end
  end

  defp found({:ok, addresses}), do: addresses
  defp found({:error, _}), do: []

  defp connect(%URI{scheme: scheme, host: host, port: port}, address, opts, deadline) do
    connect =
      Keyword.get(opts, :connect) ||
        fn scheme, address, port, name, timeout ->
          open(scheme, address, port, name, timeout, opts)
        end

    # a name written with its root dot is the same name: certificates are for it without
    name = String.trim_trailing(host, ".")

    case connect.(scheme, address, port, name, left(deadline)) do
      {:ok, connection} -> {:ok, connection}
      {:error, reason} -> {:error, failure(reason, :unreachable)}
    end
  end

  defp open(scheme, address, port, name, timeout, opts) do
    family = if tuple_size(address) == 8, do: [:inet6], else: []

    socket =
      [:binary, active: false, packet: :raw, send_timeout: timeout, send_timeout_close: true] ++
        family

    {transport, options} =
      case scheme do
        "http" -> {:gen_tcp, socket}
        "https" -> {:ssl, socket ++ tls(name, opts)}
      end

    with {:ok, opened} <- transport.connect(address, port, options, timeout),
         do: {:ok, {transport, opened}}
  end

  defp tls(name, opts) do
    options = [log_level: :none] ++ Http.ssl_options()

    options =
      case Keyword.get(opts, :cacerts) do
        nil -> options
        cacerts -> Keyword.put(options, :cacerts, cacerts)
      end

    # an address written as such has no name to send: the certificate is verified against the address
    case :inet.parse_address(String.to_charlist(name)) do
      {:ok, _} -> options
      {:error, _} -> [server_name_indication: String.to_charlist(name)] ++ options
    end
  end

  defp request(%URI{} = uri, message) do
    path = if uri.path in [nil, ""], do: "/", else: uri.path
    path = if uri.query, do: path <> "?" <> uri.query, else: path
    timestamp = DateTime.to_unix(message.at)

    headers =
      [
        {"Host", Endpoint.host(%Endpoint{url: message.url})},
        {"User-Agent", "Tejente"},
        {"Content-Type", "application/json"},
        {"Content-Length", Integer.to_string(byte_size(message.body))},
        {"Connection", "close"}
      ] ++ Signature.headers(message.secret, message.id, timestamp, message.body)

    [
      "POST ",
      path,
      " HTTP/1.1\r\n",
      Enum.map(headers, fn {name, value} -> [name, ": ", value, "\r\n"] end),
      "\r\n",
      message.body
    ]
  end

  # only the status line; an interim answer (1xx) is skipped with its headers
  defp status(transport, socket, buffer, deadline) do
    case Regex.run(~r/\AHTTP\/1\.[01] (\d{3})(?=[ \r])[^\n]*\r\n/, buffer) do
      [_, "1" <> _ = code] when code != "101" ->
        case :binary.split(buffer, "\r\n\r\n") do
          [_interim, rest] -> status(transport, socket, rest, deadline)
          [_] -> more(transport, socket, buffer, deadline)
        end

      [_, code] ->
        {:ok, String.to_integer(code)}

      nil ->
        more(transport, socket, buffer, deadline)
    end
  end

  defp more(_transport, _socket, buffer, _deadline) when byte_size(buffer) > @max_answer,
    do: {:error, :failed}

  defp more(transport, socket, buffer, deadline) do
    case transport.recv(socket, 0, left(deadline)) do
      {:ok, bytes} -> status(transport, socket, buffer <> bytes, deadline)
      {:error, reason} -> {:error, failure(reason)}
    end
  end

  defp failure(reason, other \\ :failed)
  defp failure(:timeout, _other), do: :timeout
  defp failure({:tls_alert, _}, _other), do: :certificate
  defp failure(_reason, other), do: other

  defp left(deadline), do: max(deadline - now(), 0)
  defp now, do: System.monotonic_time(:millisecond)

  defp config, do: Application.get_env(:tejente_knowledge, __MODULE__, [])
end
