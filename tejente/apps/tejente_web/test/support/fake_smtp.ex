defmodule TejenteWeb.Test.FakeSmtp do
  @moduledoc """
  An SMTP server for tests, on a port of this machine: `:starttls` speaks in clear until `STARTTLS`, `:tls`
  is encrypted from the start. It records every line it receives, each with whether the connection was
  encrypted when it arrived, so a test can prove that nothing secret reached a server it must not trust.

  Its certificate is made in the test (`certificates/1`), with its own authority: the client trusts that one
  only when the test says so.
  """
  @authority_key {:rsa, 2048, 65_537}

  @doc """
  An authority and a server certificate for `name`. `client` is what the client needs to trust it (`ssl`
  options of the adapter). `expired: true` makes a server certificate that ended yesterday.
  """
  def certificates(name \\ "localhost", opts \\ []) do
    san = {:Extension, {2, 5, 29, 17}, false, [{:dNSName, to_charlist(name)}]}
    today = Date.utc_today()

    validity =
      if opts[:expired],
        do: {ymd(Date.add(today, -30)), ymd(Date.add(today, -1))},
        else: {ymd(Date.add(today, -1)), ymd(Date.add(today, 30))}

    chain = %{
      root: [key: @authority_key],
      intermediates: [],
      peer: [key: @authority_key, extensions: [san], validity: validity]
    }

    %{server_config: server, client_config: client} =
      :public_key.pkix_test_data(%{
        server_chain: chain,
        client_chain: %{
          root: [key: @authority_key],
          intermediates: [],
          peer: [key: @authority_key]
        }
      })

    %{
      server: Keyword.take(server, [:cert, :key, :cacerts]),
      client: [cacerts: client[:cacerts]]
    }
  end

  defp ymd(date), do: {date.year, date.month, date.day}

  @doc """
  Starts a server. Options: `mode` (`:starttls`, `:tls`), `certs` (of `certificates/1`), `starttls: false`
  (does not offer it), `silent: true` (accepts and never says anything), `silent_quit: true` (never answers
  `QUIT`), `auth` (the methods it offers, `"PLAIN LOGIN"`) and `refuse` (`:auth`, `:mail`, `:rcpt` or
  `:data`), refused with a text a log must not show; `flood: {:greeting | :ehlo, :lines | :line}` answers
  that step without ever ending: lines of a reply one after another, or a single line with no end.
  """
  def start(opts) do
    {:ok, log} = Agent.start_link(fn -> [] end)

    {:ok, listen} =
      :gen_tcp.listen(0, [
        :binary,
        packet: :line,
        active: false,
        ip: {127, 0, 0, 1},
        reuseaddr: true
      ])

    {:ok, port} = :inet.port(listen)
    config = Map.new(opts)
    pid = spawn_link(fn -> accept(listen, config, log) end)
    ExUnit.Callbacks.on_exit(fn -> Process.exit(pid, :kill) end)
    %{port: port, log: log}
  end

  @doc "Every line received, as `{line, encrypted?}`, in order."
  def lines(%{log: log}), do: log |> Agent.get(& &1) |> Enum.reverse()

  @doc "Every line received, joined."
  def received(server), do: server |> lines() |> Enum.map_join(&elem(&1, 0))

  @doc "The message of the last `DATA`, without the closing dot."
  def message(server) do
    server
    |> lines()
    |> Enum.map(&elem(&1, 0))
    |> Enum.drop_while(&(&1 != "DATA\r\n"))
    |> Enum.drop(1)
    |> Enum.take_while(&(&1 != ".\r\n"))
    |> Enum.join()
  end

  @doc "A message as a reader would see it: unfolded and decoded headers, and the two parts."
  def parse(message) do
    [head, body] = String.split(message, "\r\n\r\n", parts: 2)

    headers =
      head
      |> String.replace(~r/\r\n[ \t]+/, " ")
      |> String.split("\r\n")
      |> Enum.map(fn line ->
        [name, value] = String.split(line, ": ", parts: 2)
        {name, decode_words(value)}
      end)

    [_, boundary] = Regex.run(~r/boundary="([^"]+)"/, head)

    parts =
      body
      |> String.split("--" <> boundary)
      |> Enum.drop(1)
      |> Enum.reject(&String.starts_with?(&1, "--"))
      |> Map.new(fn part ->
        [part_head, content] = String.split(part, "\r\n\r\n", parts: 2)
        [_, type] = Regex.run(~r{Content-Type: (text/\w+); charset=utf-8}, part_head)
        {type, content |> String.replace("\r\n", "") |> Base.decode64!()}
      end)

    %{headers: headers, text: parts["text/plain"], html: parts["text/html"]}
  end

  # RFC 2047, as written by the adapter: B words in UTF-8, the space between two of them is not text
  defp decode_words(value) do
    value
    |> String.replace(~r/\?=\s+=\?/, "?==?")
    |> then(
      &Regex.replace(~r/=\?UTF-8\?B\?([^?]*)\?=/, &1, fn _, word -> Base.decode64!(word) end)
    )
  end

  defp accept(listen, config, log) do
    {:ok, socket} = :gen_tcp.accept(listen)

    worker =
      spawn(fn ->
        receive do
          :go -> serve(socket, config, log)
        end
      end)

    :ok = :gen_tcp.controlling_process(socket, worker)
    send(worker, :go)
    accept(listen, config, log)
  end

  defp serve(socket, %{silent: true}, _log), do: :gen_tcp.recv(socket, 0)

  defp serve(socket, %{mode: :tls} = config, log) do
    with {:ok, secure} <- handshake(socket, config) do
      greet({:ssl, secure}, config)
      talk({:ssl, secure}, config, log)
    end
  end

  defp serve(socket, config, log) do
    greet({:gen_tcp, socket}, config)
    talk({:gen_tcp, socket}, config, log)
  end

  defp greet(conn, %{flood: {:greeting, kind}}), do: flood(conn, "220-", kind)
  defp greet(conn, _config), do: reply(conn, "220 fake ESMTP")

  # until the client leaves
  defp flood({transport, socket} = conn, code, kind) do
    chunk =
      case kind do
        :lines -> String.duplicate(code <> String.duplicate("x", 200) <> "\r\n", 500)
        :line -> String.duplicate("x", 100_000)
      end

    if kind == :line, do: transport.send(socket, code)
    keep_sending(conn, chunk)
  end

  defp keep_sending({transport, socket} = conn, chunk) do
    with :ok <- transport.send(socket, chunk), do: keep_sending(conn, chunk)
  end

  defp handshake(socket, config),
    do: :ssl.handshake(socket, config.certs.server ++ [log_level: :none], 5_000)

  defp talk({transport, socket} = conn, config, log) do
    case transport.recv(socket, 0, 30_000) do
      {:ok, line} ->
        record(log, line, transport)
        command(String.upcase(line), conn, config, log)

      {:error, _} ->
        :ok
    end
  end

  defp record(log, line, transport),
    do: Agent.update(log, &[{line, transport == :ssl} | &1])

  defp command("EHLO" <> _, conn, %{flood: {:ehlo, kind}}, _log), do: flood(conn, "250-", kind)

  defp command("EHLO" <> _, {transport, _} = conn, config, log) do
    offered =
      if transport == :gen_tcp and Map.get(config, :starttls, true),
        do: ["STARTTLS"],
        else: []

    lines = ["fake"] ++ offered ++ ["AUTH " <> Map.get(config, :auth, "PLAIN LOGIN"), "8BITMIME"]
    {last, first} = List.pop_at(lines, -1)
    for line <- first, do: reply(conn, "250-" <> line)
    reply(conn, "250 " <> last)
    talk(conn, config, log)
  end

  defp command("STARTTLS" <> _, {:gen_tcp, socket} = conn, config, log) do
    reply(conn, "220 go ahead")

    with {:ok, secure} <- handshake(socket, config) do
      talk({:ssl, secure}, config, log)
    end
  end

  # the dialog of LOGIN: the server asks for the user and then for the password
  defp command("AUTH LOGIN" <> _, {transport, socket} = conn, config, log) do
    for prompt <- ["VXNlcm5hbWU6", "UGFzc3dvcmQ6"] do
      reply(conn, "334 " <> prompt)
      {:ok, line} = transport.recv(socket, 0, 30_000)
      record(log, line, transport)
    end

    answer(conn, config, log, :auth, "235 ok", "535")
  end

  defp command("AUTH" <> _, conn, config, log),
    do: answer(conn, config, log, :auth, "235 ok", "535")

  defp command("MAIL" <> _, conn, config, log),
    do: answer(conn, config, log, :mail, "250 ok", "550")

  defp command("RCPT" <> _, conn, config, log),
    do: answer(conn, config, log, :rcpt, "250 ok", "550")

  defp command("DATA" <> _, conn, config, log) do
    reply(conn, "354 go")
    body(conn, config, log)
  end

  # never answered: it waits until the client leaves
  defp command("QUIT" <> _, {transport, socket}, %{silent_quit: true}, _log),
    do: transport.recv(socket, 0, 30_000)

  defp command("QUIT" <> _, conn, _config, _log), do: reply(conn, "221 bye")

  defp command(_, conn, config, log) do
    reply(conn, "502 no")
    talk(conn, config, log)
  end

  defp body({transport, socket} = conn, config, log) do
    {:ok, line} = transport.recv(socket, 0, 30_000)
    record(log, line, transport)

    if line == ".\r\n",
      do: answer(conn, config, log, :data, "250 queued", "554"),
      else: body(conn, config, log)
  end

  defp answer(conn, config, log, step, ok, code) do
    if config[:refuse] == step,
      do: reply(conn, code <> " SERVER-SAYS-SOMETHING nuria@estudio.es"),
      else: reply(conn, ok)

    talk(conn, config, log)
  end

  defp reply({transport, socket}, line), do: transport.send(socket, line <> "\r\n")
end
