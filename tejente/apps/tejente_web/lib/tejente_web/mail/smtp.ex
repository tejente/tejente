defmodule TejenteWeb.Mail.Smtp do
  @moduledoc """
  Sends through an SMTP server, always over an encrypted connection (ML3, ADR-115): TLS from the start
  (`tls: :tls`) or `STARTTLS` (`tls: :starttls`), and in both the certificate must be valid for the name of the
  server. Without that, neither the user, the password nor the message is sent.

  Everything comes from the configuration it is given, never from the application environment: `host`, `port`,
  `tls`, `from`, and `username` and `password` when the server asks for them (`ssl:` and `timeout:` are for
  tests). With `address:` (and `inet6:`) the connection goes to that address and the certificate is still
  verified for the name in `host` (ML6). Any failure is `{:error, :mail_failed}` and the log names only which of a closed list of reasons it
  was. The whole delivery has 15 seconds, and what the server may send is bounded: a line by its size, and all of
  it by the memory of the process that talks to it, which is ended past the limit.
  """
  @behaviour TejenteWeb.Mail

  alias TejenteWeb.Mail.Smtp.Message

  require Logger

  @timeout 15_000
  # a reply line has at most 512 bytes by RFC 5321; a longer one ends the delivery
  @line_bytes 8_192
  # far above what a delivery needs, decoded authorities included, and what a server never ending a reply reaches
  @memory_bytes 64 * 1024 * 1024

  @reasons %{
    cannot_connect: "cannot connect",
    encryption: "encryption",
    credentials_refused: "credentials refused",
    sender_or_recipient_refused: "sender or recipient refused",
    timeout: "timeout",
    other: "other"
  }

  @impl true
  def deliver(message, config) do
    case check_delivery(message, config) do
      :ok -> :ok
      {:error, _} -> {:error, :mail_failed}
    end
  end

  @impl true
  def check_delivery(message, config) do
    # apart, so that the time limit covers it all and ending it closes its connection; not linked, so that one
    # ended for its memory leaves the caller alive
    task =
      Task.Supervisor.async_nolink(TejenteWeb.MailTasks, fn ->
        bound_memory()
        attempt(message, config)
      end)

    result =
      case Task.yield(task, config[:timeout] || @timeout) || Task.shutdown(task, :brutal_kill) do
        {:ok, result} -> result
        nil -> {:error, :timeout}
        {:exit, _} -> {:error, :other}
      end

    case result do
      :ok ->
        :ok

      {:error, reason} ->
        Logger.warning("mail not sent by SMTP: #{Map.fetch!(@reasons, reason)}")
        {:error, reason}
    end
  end

  defp bound_memory do
    Process.flag(:max_heap_size, %{
      size: div(@memory_bytes, :erlang.system_info(:wordsize)),
      kill: true,
      error_logger: false,
      include_shared_binaries: true
    })
  end

  # nothing that fails here may reach a crash report, which would carry the password and the message
  defp attempt(message, config) do
    with {:ok, {_, from} = sender} <- sender(config[:from]),
         true <- Message.address?(message.to) || {:error, :sender_or_recipient_refused},
         data = Message.build(message, sender, DateTime.utc_now()),
         {:ok, socket} <- open(config[:tls], config),
         [_, helo] = String.split(from, "@"),
         {:ok, socket, extensions} <- secure(config[:tls], socket, helo, config),
         :ok <- authenticate(socket, extensions, config),
         :ok <- envelope(Mua.mail_from(socket, from, step(config))),
         :ok <- envelope(Mua.rcpt_to(socket, message.to, step(config))),
         {:ok, _receipt} <- failure(Mua.data(socket, data, step(config)), :other) do
      # accepted: the goodbye is said and not waited for, so a server silent after it cannot turn a mail
      # that was sent into a failed one, which would be sent again
      _ = Mua.quit(socket, 0)
      :ok
    end
  rescue
    _ -> {:error, :other}
  catch
    _, _ -> {:error, :other}
  end

  defp sender(from) do
    case Message.sender(from) do
      {:ok, sender} -> {:ok, sender}
      :error -> {:error, :sender_or_recipient_refused}
    end
  end

  # :ssl logs the alerts of a failed handshake by itself, with what the server sent
  defp ssl_options(config),
    do: [log_level: :none, packet_size: @line_bytes] ++ (config[:ssl] || [])

  defp address(config), do: config[:address] || config[:host]

  defp step(config), do: config[:timeout] || @timeout

  defp open(:tls, config) do
    options =
      [server_name_indication: to_charlist(config[:host])] ++
        ssl_options(config) ++ family(config)

    connected(Mua.connect(:ssl, address(config), config[:port], options, step(config)))
  end

  defp open(:starttls, config) do
    options = [packet_size: @line_bytes] ++ family(config)
    connected(Mua.connect(:tcp, address(config), config[:port], options, step(config)))
  end

  defp family(config), do: if(config[:inet6], do: [inet6: true], else: [])

  defp connected({:ok, socket, _banner}), do: {:ok, socket}

  defp connected({:error, %Mua.TransportError{reason: {:tls_alert, _}}}),
    do: {:error, :encryption}

  defp connected(error), do: failure(error, :cannot_connect)

  defp secure(:tls, socket, helo, config) do
    with {:ok, extensions} <- failure(Mua.ehlo(socket, helo, step(config)), :other),
         do: {:ok, socket, extensions}
  end

  defp secure(:starttls, socket, helo, config) do
    with {:ok, offered} <- failure(Mua.ehlo(socket, helo, step(config)), :other),
         true <- Enum.any?(offered, &(String.upcase(&1) == "STARTTLS")) || {:error, :encryption},
         {:ok, secured} <-
           failure(
             Mua.starttls(socket, config[:host], ssl_options(config), step(config)),
             :encryption
           ),
         {:ok, extensions} <- failure(Mua.ehlo(secured, helo, step(config)), :other) do
      {:ok, secured, extensions}
    end
  end

  defp authenticate(socket, extensions, config) do
    case config[:username] do
      nil ->
        :ok

      username ->
        credentials = [username: username, password: config[:password]]

        socket
        |> Mua.auth(method(extensions), credentials, step(config))
        |> failure(:credentials_refused)
    end
  end

  # PLAIN where the server offers it; LOGIN where it only offers that
  defp method(extensions) do
    offered =
      Enum.find_value(extensions, [], fn extension ->
        case String.split(String.upcase(extension)) do
          ["AUTH" | methods] -> methods
          _ -> nil
        end
      end)

    if "PLAIN" in offered or "LOGIN" not in offered, do: :plain, else: :login
  end

  defp envelope({:error, %Mua.SMTPError{code: code}}) when code in [530, 535],
    do: {:error, :credentials_refused}

  defp envelope(result), do: failure(result, :sender_or_recipient_refused)

  # what a failed command of `Mua` means: a silence is a timeout, a lost connection is not a refusal, and
  # `reason` is what the server refusing it stands for
  defp failure({:error, %Mua.TransportError{reason: :timeout}}, _), do: {:error, :timeout}

  defp failure({:error, %Mua.TransportError{}}, reason)
       when reason not in [:encryption, :cannot_connect],
       do: {:error, :other}

  defp failure({:error, _}, reason), do: {:error, reason}
  defp failure(result, _), do: result
end
