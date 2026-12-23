defmodule TejenteWeb.Mail.SmtpWebTest do
  # ML3 (SPRINT-107): the mails of the web reach an SMTP server, with TLS from the start and with STARTTLS.
  use TejenteWeb.Test.ConnCase, async: false

  alias TejenteWeb.InvitationLink
  alias TejenteWeb.Mail.Smtp
  alias TejenteWeb.Test.{FakeSmtp, McpHelpers, OAuthFlow}

  setup_all do
    {:ok, certs: FakeSmtp.certificates()}
  end

  setup do
    previous = Application.get_env(:tejente_web, TejenteWeb.Mail)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:tejente_web, TejenteWeb.Mail, previous),
        else: Application.delete_env(:tejente_web, TejenteWeb.Mail)
    end)
  end

  defp smtp(mode, certs) do
    server = FakeSmtp.start(mode: mode, certs: certs)

    Application.put_env(:tejente_web, TejenteWeb.Mail,
      adapter: Smtp,
      host: "localhost",
      port: server.port,
      tls: mode,
      username: "red",
      password: "secret-password",
      from: "Tejente <red@example.com>",
      public_url: "http://localhost",
      ssl: certs.client
    )

    server
  end

  # recovery and PIN leave the request: wait until the whole message is there
  defp arrived(server, tries \\ 200) do
    if String.contains?(FakeSmtp.received(server), "\r\n.\r\n") do
      parsed = server |> FakeSmtp.message() |> FakeSmtp.parse()
      %{parsed | headers: Map.new(parsed.headers)}
    else
      assert tries > 0, "no mail arrived"
      Process.sleep(20)
      arrived(server, tries - 1)
    end
  end

  for mode <- [:starttls, :tls] do
    test "ML3 #{mode}: the invitation arrives in Spanish with both parts", ctx do
      server = smtp(unquote(mode), ctx.certs)
      # the language of whoever invites: the recipient has no account yet
      Gettext.put_locale(TejenteWeb.Gettext, "es")

      assert %{mail: :sent, link: link} =
               InvitationLink.deliver(
                 %{
                   network_id: "estudio",
                   email: "nueva@example.com",
                   actor_id: "nueva",
                   expires_at: ~U[2026-12-30 10:00:00Z]
                 },
                 "inv_token",
                 "Estudio Ñandú"
               )

      mail = arrived(server)
      assert mail.headers["Subject"] == "Te invitan a Estudio Ñandú"
      assert mail.text =~ "invitado"
      assert mail.text =~ link
      assert mail.html =~ "<p>"
      assert mail.html =~ link
    end

    test "ML3 #{mode}: the recovery of a password arrives in Spanish with both parts", ctx do
      user = create_user()
      server = smtp(unquote(mode), ctx.certs)
      post(build_conn(), ~p"/password/recover", %{user: %{email: user.email}})

      mail = arrived(server)
      assert mail.headers["To"] == user.email
      assert mail.headers["Subject"] == "Elige una contraseña nueva"
      assert mail.text =~ "contraseña"
      assert mail.text =~ "http://localhost/password/reset?token="
      assert mail.html =~ "contraseña"
    end

    test "ML3 #{mode}: the PIN arrives in Spanish with both parts", ctx do
      network = McpHelpers.create_network(McpHelpers.unique("smtp"))
      user = create_user()

      :ok =
        Tejente.Networks.Memberships.Application.AddMember.run(%{
          actor: Tejente.Shared.Actor.system(),
          network: network,
          user_id: user.id,
          actor_id: "laura",
          kind: :person,
          roles: [],
          admin: false
        })

      OAuthFlow.pilot([network])
      server = smtp(unquote(mode), ctx.certs)
      client = OAuthFlow.register("Muse")
      conn = OAuthFlow.open(OAuthFlow.authorize_params(client, network, OAuthFlow.verifier()))
      OAuthFlow.submit(conn, "/oauth/authorize/email", %{"email" => user.email})

      mail = arrived(server)
      assert mail.headers["To"] == user.email
      assert mail.headers["Subject"] =~ "Tu PIN para conectar un agente"
      assert mail.text =~ ~r/Tu PIN: \d{6}/
      assert mail.html =~ "red"
    end
  end
end
