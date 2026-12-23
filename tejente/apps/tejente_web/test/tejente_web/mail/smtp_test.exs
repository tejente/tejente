defmodule TejenteWeb.Mail.SmtpTest do
  # ML3 (SPRINT-107): the SMTP adapter, always over an encrypted connection.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias TejenteWeb.Mail.Smtp
  alias TejenteWeb.Test.FakeSmtp

  @password "smtp-pa55word-secret"
  @message %{
    to: "nuria@estudio.es",
    subject: "Te invitan a Estudio: diseño y añadidos, con un asunto largo de más de una línea",
    text: "Hola, Iñaki.\n.una línea que empieza por punto\nAdiós.\n",
    html: "<p>Hola, Iñaki. ¿Qué tal?</p>\n"
  }

  setup_all do
    {:ok, certs: FakeSmtp.certificates()}
  end

  defp config(server, certs, tls, extra \\ []) do
    Keyword.merge(
      [
        host: "localhost",
        port: server.port,
        tls: tls,
        username: "red@estudio.es",
        password: @password,
        from: "Red del Estudio Ñ <red@estudio.es>",
        ssl: certs.client
      ],
      extra
    )
  end

  defp deliver(mode, certs, server_opts \\ [], extra \\ [], message \\ @message) do
    server = FakeSmtp.start([mode: mode, certs: certs] ++ server_opts)
    {Smtp.deliver(message, config(server, certs, mode, extra)), server}
  end

  for mode <- [:starttls, :tls] do
    test "ML3 #{mode}: the message arrives with subject, sender, text and HTML intact", ctx do
      {result, server} = deliver(unquote(mode), ctx.certs)
      assert result == :ok

      %{headers: headers, text: text, html: html} =
        server |> FakeSmtp.message() |> FakeSmtp.parse()

      headers = Map.new(headers)
      assert headers["Subject"] == @message.subject
      assert headers["From"] == "Red del Estudio Ñ <red@estudio.es>"
      assert headers["To"] == "nuria@estudio.es"
      assert headers["MIME-Version"] == "1.0"
      assert headers["Date"] =~ ~r/^\w{3}, \d{2} \w{3} \d{4} \d{2}:\d{2}:\d{2} \+0000$/
      assert headers["Message-ID"] =~ ~r/^<[^@\s]+@estudio\.es>$/
      assert text == String.replace(@message.text, "\n", "\r\n")
      assert html == String.replace(@message.html, "\n", "\r\n")

      received = FakeSmtp.received(server)
      assert received =~ "MAIL FROM: <red@estudio.es>\r\n"
      assert received =~ "RCPT TO: <nuria@estudio.es>\r\n"

      # every line of the headers within what a server takes
      for line <- String.split(FakeSmtp.message(server), "\r\n"),
          do: assert(byte_size(line) <= 78)
    end

    test "ML3 #{mode}: user, password and message only go encrypted", ctx do
      {:ok, server} = deliver(unquote(mode), ctx.certs)

      for {line, encrypted?} <- FakeSmtp.lines(server),
          String.starts_with?(line, ["AUTH", "MAIL", "RCPT", "DATA"]),
          do: assert(encrypted?)
    end
  end

  for mode <- [:starttls, :tls], step <- [:greeting, :ehlo], kind <- [:lines, :line] do
    test "ML3 ML6 #{mode}: a server that never ends its #{step} (#{kind}) is cut off at once",
         ctx do
      server =
        FakeSmtp.start(
          mode: unquote(mode),
          certs: ctx.certs,
          flood: {unquote(step), unquote(kind)}
        )

      config = config(server, ctx.certs, unquote(mode), timeout: 20_000)

      capture_log(fn ->
        {elapsed, answer} = :timer.tc(Smtp, :check_delivery, [@message, config], :millisecond)
        assert {:error, reason} = answer
        assert reason != :timeout
        assert elapsed < 8_000
      end)
    end
  end

  test "ML3 a relay that authorizes by address gets no AUTH", ctx do
    {result, server} = deliver(:starttls, ctx.certs, [], username: nil, password: nil)
    assert result == :ok
    refute FakeSmtp.received(server) =~ "AUTH"
  end

  test "ML3 a server that only offers LOGIN gets user and password that way, encrypted", ctx do
    {result, server} = deliver(:starttls, ctx.certs, auth: "LOGIN")
    assert result == :ok

    sent = Enum.map(FakeSmtp.lines(server), &elem(&1, 0))
    login = Enum.drop_while(sent, &(&1 != "AUTH LOGIN\r\n"))

    assert Enum.take(login, 3) == [
             "AUTH LOGIN\r\n",
             Base.encode64("red@estudio.es") <> "\r\n",
             Base.encode64(@password) <> "\r\n"
           ]

    for {line, encrypted?} <- FakeSmtp.lines(server),
        line in login,
        do: assert(encrypted?)
  end

  for mode <- [:starttls, :tls] do
    test "ML3 #{mode}: an accepted mail is sent even if the server never answers the goodbye",
         ctx do
      started = System.monotonic_time(:millisecond)
      {result, server} = deliver(unquote(mode), ctx.certs, silent_quit: true)

      assert result == :ok
      assert System.monotonic_time(:millisecond) - started < 3_000
      assert FakeSmtp.message(server) != ""
    end
  end

  defp assert_nothing_sent(server) do
    for {line, _} <- FakeSmtp.lines(server),
        do: refute(String.starts_with?(line, ["AUTH", "MAIL", "RCPT", "DATA"]))

    received = FakeSmtp.received(server)
    refute received =~ Base.encode64(@password)
    refute received =~ Base.encode64(<<0, "red@estudio.es", 0, @password::binary>>)
    refute received =~ "nuria@estudio.es"
  end

  test "ML3 a server that does not offer STARTTLS receives neither user, password nor message",
       ctx do
    log =
      capture_log(fn ->
        {result, server} = deliver(:starttls, ctx.certs, starttls: false)
        assert result == {:error, :mail_failed}
        assert_nothing_sent(server)
      end)

    assert log =~ "encryption"
  end

  for {name, host, opts} <- [
        {"expired certificate", "localhost", [expired: true]},
        {"certificate of another name", "other.example", []}
      ],
      mode <- [:starttls, :tls] do
    test "ML3 #{mode}: a server with an #{name} receives nothing", _ctx do
      certs = FakeSmtp.certificates(unquote(host), unquote(opts))

      log =
        capture_log(fn ->
          {result, server} = deliver(unquote(mode), certs)
          assert result == {:error, :mail_failed}
          assert_nothing_sent(server)
        end)

      assert log =~ "encryption"
    end
  end

  test "ML3 a certificate of an authority nobody trusts is refused", ctx do
    other = FakeSmtp.certificates()
    server = FakeSmtp.start(mode: :starttls, certs: ctx.certs)

    capture_log(fn ->
      assert Smtp.deliver(@message, config(server, other, :starttls)) == {:error, :mail_failed}
    end)

    assert_nothing_sent(server)
  end

  test "ML3 a line break in an address, a name or a subject adds no header and no recipient",
       ctx do
    {result, server} =
      deliver(:starttls, ctx.certs, [], [from: "Red\r\nBcc: espia@x.es <red@estudio.es>"], %{
        @message
        | subject: "Hola\r\nBcc: espia@x.es\n\nfin"
      })

    assert result == :ok
    %{headers: headers} = server |> FakeSmtp.message() |> FakeSmtp.parse()

    assert Enum.map(headers, &elem(&1, 0)) ==
             ~w(From To Subject Date Message-ID MIME-Version Content-Type)

    refute FakeSmtp.received(server) =~ "RCPT TO: <espia"

    for bad <- [
          "a@x.es\r\nRCPT TO: <espia@x.es>",
          "a@x.es>\r\nBcc: espia@x.es",
          "a@x.es, b@x.es",
          "a @x.es"
        ] do
      capture_log(fn ->
        {result, server} =
          deliver(:starttls, ctx.certs, [], [], %{@message | to: bad})

        assert result == {:error, :mail_failed}
        assert FakeSmtp.received(server) == ""
      end)
    end
  end

  test "ML3 a failure names its reason and no log holds password, recipient, content or server text",
       ctx do
    cases = [
      {[refuse: :auth], "credentials refused"},
      {[refuse: :mail], "sender or recipient refused"},
      {[refuse: :rcpt], "sender or recipient refused"},
      {[refuse: :data], "other"},
      {[starttls: false], "encryption"}
    ]

    for {server_opts, reason} <- cases do
      log =
        capture_log([level: :debug], fn ->
          {result, _} = deliver(:starttls, ctx.certs, server_opts)
          assert result == {:error, :mail_failed}
        end)

      assert log =~ "mail not sent by SMTP: #{reason}"
      refute_secrets(log)
    end

    log =
      capture_log([level: :debug], fn ->
        assert Smtp.deliver(@message, config(%{port: 1}, ctx.certs, :starttls)) ==
                 {:error, :mail_failed}
      end)

    assert log =~ "mail not sent by SMTP: cannot connect"
    refute_secrets(log)
  end

  defp refute_secrets(log) do
    for secret <- [
          @password,
          Base.encode64(@password),
          "nuria@estudio.es",
          "Iñaki",
          "SERVER-SAYS-SOMETHING"
        ],
        do: refute(log =~ secret)
  end

  test "ML3 a server that accepts and never answers ends in 15 seconds with mail_failed", ctx do
    started = System.monotonic_time(:millisecond)

    log =
      capture_log(fn ->
        {result, _} = deliver(:starttls, ctx.certs, silent: true)
        assert result == {:error, :mail_failed}
      end)

    elapsed = System.monotonic_time(:millisecond) - started
    assert elapsed >= 14_900 and elapsed < 17_000
    assert log =~ "mail not sent by SMTP: timeout"
  end
end
