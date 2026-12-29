defmodule Tejente.Knowledge.ExternalSenderTest do
  # The signed sender of external systems (XS8, XS9, ADR-141). Every server here is on this machine.
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.ExternalSystems.Domain.{Message, Signature}
  alias Tejente.Knowledge.ExternalSystems.Infrastructure.HttpSender

  @secret "whsec_dGVqZW50ZS1leGFtcGxlLXNpZ25pbmctc2VjcmV0IQ=="
  @at ~U[2026-12-10 10:00:00Z]
  @doc_path Path.expand("../../../../../../docs/EXTERNAL_SYSTEMS.md", __DIR__)

  defp message(url),
    do: %Message{url: url, secret: @secret, id: "msg_1", at: @at, body: ~s({"type":"test"})}

  # a lookup that answers these addresses and says each time it is asked
  defp lookup(addresses) do
    test = self()

    fn host, family ->
      send(test, {:lookup, to_string(host), family})

      size = if family == :inet, do: 4, else: 8

      case Enum.filter(addresses, &(tuple_size(&1) == size)) do
        [] -> {:error, :nxdomain}
        found -> {:ok, found}
      end
    end
  end

  # records what it would connect to, and connects nowhere
  defp no_connect do
    test = self()

    fn scheme, address, port, name, _timeout ->
      send(test, {:connect, scheme, address, port, name})
      {:error, :econnrefused}
    end
  end

  defp send_to(url, opts), do: HttpSender.deliver(nil, message(url), opts)

  # a server of one request: `reply` writes the answer
  defp server(reply, tls \\ nil) do
    test = self()

    {:ok, listen} =
      if tls,
        do: :ssl.listen(0, [:binary, active: false, ip: {127, 0, 0, 1}, log_level: :none] ++ tls),
        else: :gen_tcp.listen(0, [:binary, active: false, ip: {127, 0, 0, 1}])

    {:ok, port} = port(listen, tls)
    pid = spawn_link(fn -> accept(listen, tls, reply, test) end)
    on_exit(fn -> Process.exit(pid, :kill) end)
    port
  end

  defp port(listen, nil), do: :inet.port(listen)

  defp port(listen, _tls) do
    {:ok, {_, port}} = :ssl.sockname(listen)
    {:ok, port}
  end

  defp accept(listen, nil, reply, test) do
    {:ok, socket} = :gen_tcp.accept(listen)
    serve(:gen_tcp, socket, reply, test)
    accept(listen, nil, reply, test)
  end

  defp accept(listen, tls, reply, test) do
    {:ok, pending} = :ssl.transport_accept(listen)

    case :ssl.handshake(pending, 5000) do
      {:ok, socket} ->
        {:ok, info} = :ssl.connection_information(socket, [:sni_hostname])
        send(test, {:sni, info[:sni_hostname]})
        serve(:ssl, socket, reply, test)

      {:error, _} ->
        :ok
    end

    accept(listen, tls, reply, test)
  end

  defp serve(transport, socket, reply, test) do
    send(test, {:request, read_request(transport, socket, "")})
    reply.(fn bytes -> transport.send(socket, bytes) end)
    transport.close(socket)
  end

  defp read_request(transport, socket, buffer) do
    with [head, body] <- :binary.split(buffer, "\r\n\r\n"),
         [_, length] <- Regex.run(~r/content-length: (\d+)/i, head),
         true <- byte_size(body) >= String.to_integer(length) do
      buffer
    else
      _ ->
        {:ok, more} = transport.recv(socket, 0, 5000)
        read_request(transport, socket, buffer <> more)
    end
  end

  defp answer(status), do: fn write -> write.("HTTP/1.1 #{status} X\r\n\r\n") end

  defp certificate(name) do
    san = {:Extension, {2, 5, 29, 17}, false, [dNSName: String.to_charlist(name)]}
    key = [digest: :sha256, key: {:namedCurve, :secp256r1}]

    %{server_config: server, client_config: client} =
      :public_key.pkix_test_data(%{
        server_chain: %{root: key, intermediates: [], peer: [extensions: [san]] ++ key},
        client_chain: %{root: key, intermediates: [], peer: key}
      })

    {Keyword.take(server, [:cert, :key]), client[:cacerts]}
  end

  describe "where it may go" do
    test "XS9 refuses http unless the installation allows private addresses" do
      assert send_to("http://hooks.example.com", connect: no_connect()) == {:error, :insecure}
      refute_received {:lookup, _, _}
      refute HttpSender.accepts?(nil, "http://hooks.example.com")
      assert HttpSender.accepts?(nil, "https://hooks.example.com")
    end

    for {name, address} <- [
          {"loopback", {127, 0, 0, 1}},
          {"private", {10, 1, 2, 3}},
          {"link-local", {169, 254, 169, 254}},
          {"CGNAT", {100, 64, 0, 9}},
          {"zero", {0, 0, 0, 0}},
          {"multicast", {224, 0, 0, 1}},
          {"IPv6 loopback", {0, 0, 0, 0, 0, 0, 0, 1}},
          {"IPv6 link-local", {0xFE80, 0, 0, 0, 0, 0, 0, 1}},
          {"unique local", {0xFD00, 0, 0, 0, 0, 0, 0, 1}},
          {"IPv4-mapped", {0, 0, 0, 0, 0, 0xFFFF, 0x7F00, 1}}
        ] do
      test "XS9 refuses a name that answers #{name}, also among public ones, and connects to nothing" do
        for addresses <- [
              [unquote(Macro.escape(address))],
              [{93, 184, 216, 34}, unquote(Macro.escape(address))]
            ] do
          assert send_to("https://hooks.example.com",
                   lookup: lookup(addresses),
                   connect: no_connect()
                 ) == {:error, :refused_address}
        end

        refute_received {:connect, _, _, _, _}
      end
    end

    test "XS9 refuses a private address written in the URL, in any of its forms" do
      for url <- ~w(https://127.0.0.1 https://127.1 https://0x7f000001 https://[::1]
                    https://[::ffff:10.0.0.1] https://169.254.169.254/latest) do
        assert send_to(url, connect: no_connect()) == {:error, :refused_address}, url
      end

      refute_received {:connect, _, _, _, _}
    end

    test "XS9 says when the name has no address" do
      assert send_to("https://hooks.example.com", lookup: lookup([])) == {:error, :unresolved}
    end

    test "XS9 resolves once and connects to the address that was checked, naming the host" do
      assert send_to("https://hooks.example.com:8443/in",
               lookup: lookup([{93, 184, 216, 34}]),
               connect: no_connect()
             ) == {:error, :unreachable}

      assert_received {:connect, "https", {93, 184, 216, 34}, 8443, "hooks.example.com"}
      assert_received {:lookup, "hooks.example.com", :inet}
      assert_received {:lookup, "hooks.example.com", :inet6}
      refute_received {:lookup, _, _}
    end

    test "XS9 with private addresses allowed, http and a local address pass" do
      port = server(answer(200))

      assert send_to("http://receiver.test:#{port}/hook?a=1",
               allow_private: true,
               lookup: lookup([{127, 0, 0, 1}])
             ) == {:ok, 200}

      assert_received {:request, request}
      assert request =~ "POST /hook?a=1 HTTP/1.1\r\n"
      assert request =~ "Host: receiver.test:#{port}\r\n"
    end
  end

  describe "what it sends and reads" do
    defp local(reply, opts \\ []) do
      port = server(reply)
      send_to("http://127.0.0.1:#{port}", [allow_private: true] ++ opts)
    end

    test "XS8 signs what it sends in the format of Standard Webhooks" do
      assert local(answer(200)) == {:ok, 200}
      assert_received {:request, request}
      [head, body] = String.split(request, "\r\n\r\n", parts: 2)

      assert body == ~s({"type":"test"})
      assert head =~ "webhook-id: msg_1\r\n"
      assert head =~ "webhook-timestamp: #{DateTime.to_unix(@at)}\r\n"

      assert head =~
               "webhook-signature: " <>
                 Signature.sign(@secret, "msg_1", DateTime.to_unix(@at), body)
    end

    test "XS9 answers the status and follows no redirect" do
      port =
        server(fn write ->
          write.("HTTP/1.1 302 Found\r\nLocation: http://127.0.0.1:1/x\r\n\r\n")
        end)

      assert send_to("http://127.0.0.1:#{port}", allow_private: true) == {:ok, 302}
      assert_received {:request, _}
      refute_receive {:request, _}, 100
    end

    test "XS9 does not wait for the body, however long" do
      reply = fn write ->
        write.("HTTP/1.1 200 OK\r\nContent-Length: 1000000000\r\n\r\n")
        Process.sleep(2000)
      end

      assert local(reply, timeout: 1000) == {:ok, 200}
    end

    test "XS9 reads past an interim answer" do
      reply = fn write ->
        write.("HTTP/1.1 103 Early\r\nLink: x\r\n\r\nHTTP/1.1 204 No\r\n\r\n")
      end

      assert local(reply) == {:ok, 204}
    end

    test "XS9 takes a status of three digits only, with or without a reason" do
      assert local(fn write -> write.("HTTP/1.1 2000 OK\r\n\r\n") end) == {:error, :failed}
      assert local(fn write -> write.("HTTP/1.1 200\r\n\r\n") end) == {:ok, 200}
    end

    test "XS9 verifies a name written with a trailing dot as the name without it" do
      {tls, cacerts} = certificate("receiver.test")
      port = server(answer(200), tls)
      opts = [allow_private: true, lookup: lookup([{127, 0, 0, 1}]), cacerts: cacerts]

      assert send_to("https://receiver.test.:#{port}", opts) == {:ok, 200}
      assert_received {:sni, ~c"receiver.test"}
    end

    test "XS9 gives up after the time of the whole delivery, also when the answer trickles" do
      reply = fn write ->
        for byte <- String.graphemes("HTTP/1.1 200 OK"), do: write.(byte) && Process.sleep(100)
      end

      started = System.monotonic_time(:millisecond)
      assert local(reply, timeout: 400) == {:error, :timeout}
      assert System.monotonic_time(:millisecond) - started < 1500
    end

    test "XS9 says no answer of an endless line, a closed connection or nothing listening" do
      assert local(fn write -> write.(String.duplicate("x", 100_000)) end) == {:error, :failed}
      assert local(fn _ -> :ok end) == {:error, :failed}

      {:ok, listen} = :gen_tcp.listen(0, ip: {127, 0, 0, 1})
      {:ok, port} = :inet.port(listen)
      :gen_tcp.close(listen)

      assert send_to("http://127.0.0.1:#{port}", allow_private: true) == {:error, :unreachable}
    end

    test "XS9 verifies the certificate for the name, at the checked address" do
      {tls, cacerts} = certificate("receiver.test")
      port = server(answer(200), tls)

      opts = [allow_private: true, lookup: lookup([{127, 0, 0, 1}]), cacerts: cacerts]

      assert send_to("https://receiver.test:#{port}", opts) == {:ok, 200}
      assert_received {:sni, ~c"receiver.test"}

      assert send_to("https://other.test:#{port}", opts) == {:error, :certificate}

      assert send_to("https://receiver.test:#{port}", Keyword.delete(opts, :cacerts)) ==
               {:error, :certificate}
    end
  end

  test "XS8 the example of the page for receivers verifies with the steps it gives" do
    page = File.read!(@doc_path)

    value = fn name ->
      [_, value] = Regex.run(~r/^#{name}: (.+)$/m, page)
      value
    end

    secret = value.("secret")
    id = value.("webhook-id")
    timestamp = value.("webhook-timestamp")
    [_, body] = Regex.run(~r/```json\n(.+?)\n```/s, page)

    "whsec_" <> encoded = secret
    signed = id <> "." <> timestamp <> "." <> body
    mac = :crypto.mac(:hmac, :sha256, Base.decode64!(encoded), signed)

    assert value.("webhook-signature") == "v1," <> Base.encode64(mac)

    assert value.("webhook-signature") ==
             Signature.sign(secret, id, String.to_integer(timestamp), body)
  end
end
