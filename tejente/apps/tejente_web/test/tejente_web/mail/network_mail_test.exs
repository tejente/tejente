defmodule TejenteWeb.Mail.NetworkMailTest do
  # ML7: a message of a network goes by its own mail, else by the one of the instance, else nowhere.
  use TejenteWeb.Test.ConnCase, async: false

  import ExUnit.CaptureLog
  import TejenteWeb.Test.NetworkMailHelpers

  alias Tejente.Networks.Settings.Application.SaveNetworkMail
  alias Tejente.Networks.Settings.Infrastructure.NetworkMailCipher
  alias Tejente.Networks.Shared.Infrastructure.Repo
  alias Tejente.Shared.Actor
  alias TejenteWeb.Mail
  alias TejenteWeb.Mail.NetworkMail
  alias TejenteWeb.Test.{AuthHelpers, FakeSmtp, McpHelpers}

  @message %{to: "nuria@estudio.es", subject: "Hola", text: "texto", html: "<p>html</p>"}

  setup do
    restore_mail()
    instance_mail()
    network_answers()

    admin = AuthHelpers.create_user()

    for network <- ["estudio", "taller"] do
      McpHelpers.create_network(network)
      McpHelpers.add_member(network, admin, "ana", [], true)
    end

    %{admin: admin}
  end

  test "ML7 the mail of the network, then the one of the instance, then none", %{admin: admin} do
    own_mail("estudio", admin)
    assert Mail.enabled_for?("estudio")
    assert :ok = Mail.deliver_for("estudio", @message)
    assert_received {:network_mail, %{"from" => "estudio@own.es", "key" => "re_network"}}
    refute_received {:instance_mail, _}

    assert :ok = Mail.deliver_for("taller", @message)
    assert_received {:instance_mail, %{"from" => "Instance <instance@tejente.es>"}}

    no_instance_mail()
    refute Mail.enabled_for?("taller")
    assert {:error, :mail_unavailable} = Mail.deliver_for("taller", @message)
    assert Mail.enabled_for?("estudio")
    assert :ok = Mail.deliver_for("estudio", @message)
  end

  test "ML7 when its own fails it goes once by the instance and the administrator sees why", %{
    admin: admin
  } do
    own_mail("estudio", admin)
    network_answers(401)

    log = capture_log(fn -> assert :ok = Mail.deliver_for("estudio", @message) end)
    refute log =~ "re_network"
    assert_received {:network_mail, _}
    assert_received {:instance_mail, _}
    refute_received {:instance_mail, _}
    assert %{failure: "credentials_refused", failed_at: %DateTime{}} = view("estudio", admin)

    network_answers()
    assert :ok = Mail.deliver_for("estudio", @message)
    assert %{failure: nil} = view("estudio", admin)
  end

  test "ML7 with no instance mail, or both failing, it is a failure", %{admin: admin} do
    own_mail("estudio", admin)
    network_answers(500)
    instance_mail(500)
    capture_log(fn -> assert {:error, :mail_failed} = Mail.deliver_for("estudio", @message) end)

    no_instance_mail()
    capture_log(fn -> assert {:error, :mail_failed} = Mail.deliver_for("estudio", @message) end)
  end

  test "ML5 ML7 a secret that cannot be read any more falls back and says so", %{admin: admin} do
    own_mail("estudio", admin)
    previous = Application.fetch_env!(:tejente_networks, NetworkMailCipher)
    on_exit(fn -> Application.put_env(:tejente_networks, NetworkMailCipher, previous) end)

    Application.put_env(:tejente_networks, NetworkMailCipher,
      key: Base.encode64(:binary.copy("k", 32))
    )

    assert :ok = Mail.deliver_for("estudio", @message)
    assert_received {:instance_mail, _}
    refute_received {:network_mail, _}
    assert %{failure: "unreadable", unreadable?: true} = view("estudio", admin)
  end

  test "ML7 no transaction is open while a message is sent", %{admin: admin} do
    own_mail("estudio", admin)
    test = self()

    Application.put_env(:tejente_web, Mail.NetworkMail,
      post: fn _, _, _ ->
        send(test, {:in_transaction, Repo.in_transaction?()})
        {:ok, 200, "{}"}
      end
    )

    assert :ok = Mail.deliver_for("estudio", @message)
    assert_received {:in_transaction, false}
  end

  defp smtp(network, admin, attrs) do
    input =
      Map.merge(
        %{
          actor: Actor.user(admin.id, []),
          network: network,
          provider: "smtp",
          from: "#{network}@own.es",
          host: "localhost",
          encryption: "starttls",
          username: network,
          secret: "secret-of-" <> network,
          test: fn _ -> :ok end
        },
        attrs
      )

    :ok = SaveNetworkMail.run(input)
  end

  defp over_smtp(certs, extra \\ []),
    do:
      Application.put_env(
        :tejente_web,
        Mail.NetworkMail,
        [allow_private: true, ssl: certs.client] ++ extra
      )

  test "ML7 two networks with different mails never mix them, also sending at once", %{
    admin: admin
  } do
    certs = FakeSmtp.certificates()
    over_smtp(certs)

    servers =
      for {network, mode} <- [{"estudio", :starttls}, {"taller", :tls}], into: %{} do
        server = FakeSmtp.start(mode: mode, certs: certs)

        smtp(network, admin, %{
          port: Integer.to_string(server.port),
          encryption: Atom.to_string(mode)
        })

        {network, server}
      end

    ["estudio", "taller"]
    |> List.duplicate(8)
    |> List.flatten()
    |> Task.async_stream(&assert(:ok = Mail.deliver_for(&1, @message)), max_concurrency: 16)
    |> Stream.run()

    for {network, other} <- [{"estudio", "taller"}, {"taller", "estudio"}] do
      received = FakeSmtp.received(servers[network])
      assert received =~ "MAIL FROM: <#{network}@own.es>"
      refute received =~ "#{other}@own.es"
      refute received =~ Base.encode64("\0#{other}\0secret-of-#{other}")
      assert received =~ Base.encode64("\0#{network}\0secret-of-#{network}")
    end

    refute_received {:instance_mail, _}
  end

  test "ML6 the connection goes to the checked address with the certificate verified for the name",
       %{admin: admin} do
    certs = FakeSmtp.certificates()

    for mode <- [:starttls, :tls] do
      server = FakeSmtp.start(mode: mode, certs: certs)
      over_smtp(certs, lookup: fn _, family -> resolved(family) end)

      delivery = %{
        provider: "smtp",
        from: "a@own.es",
        host: "other.test",
        port: server.port,
        encryption: Atom.to_string(mode),
        username: "u",
        secret: fn -> "s3cret" end
      }

      capture_log(fn ->
        assert {:error, :encryption} = NetworkMail.check_delivery(delivery, @message)
      end)

      refute FakeSmtp.received(server) =~ Base.encode64("\0u\0s3cret")
    end

    server = FakeSmtp.start(mode: :tls, certs: certs)
    smtp("estudio", admin, %{port: Integer.to_string(server.port), encryption: "tls"})
    over_smtp(certs)
    assert :ok = Mail.deliver_for("estudio", @message)
    assert FakeSmtp.received(server) =~ "RCPT TO: <nuria@estudio.es>"
  end

  defp resolved(:inet), do: {:ok, [{127, 0, 0, 1}]}
  defp resolved(:inet6), do: {:error, :nxdomain}

  test "ML6 looking the name up counts in the time of the whole delivery" do
    Application.put_env(:tejente_web, Mail.NetworkMail,
      allow_private: true,
      timeout: 300,
      lookup: fn _, _ ->
        Process.sleep(3_000)
        {:ok, [{127, 0, 0, 1}]}
      end
    )

    delivery = %{
      provider: "smtp",
      from: "a@own.es",
      host: "slow.test",
      port: 587,
      encryption: "starttls",
      username: nil,
      secret: fn -> nil end
    }

    {elapsed, answer} =
      :timer.tc(NetworkMail, :check_delivery, [delivery, @message], :millisecond)

    assert answer == {:error, :timeout}
    assert elapsed < 2_000
  end

  test "ML6 an internal address or an unusual port is refused without connecting", %{admin: admin} do
    certs = FakeSmtp.certificates()
    server = FakeSmtp.start(mode: :starttls, certs: certs)
    smtp("estudio", admin, %{port: Integer.to_string(server.port)})
    Application.put_env(:tejente_web, Mail.NetworkMail, ssl: certs.client)

    capture_log(fn -> assert :ok = Mail.deliver_for("estudio", @message) end)
    assert FakeSmtp.lines(server) == []
    assert_received {:instance_mail, _}
    assert %{failure: "cannot_connect"} = view("estudio", admin)

    delivery = %{
      provider: "smtp",
      from: "a@own.es",
      host: "localhost",
      port: 587,
      encryption: "starttls",
      username: nil,
      secret: fn -> nil end
    }

    assert {:error, :refused_address} = NetworkMail.check_delivery(delivery, @message)
  end
end
