defmodule TejenteWeb.MailTest do
  # ML1: the Resend adapter and its degradation; the invitation e-mail.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias TejenteWeb.Mail
  alias TejenteWeb.Mail.{InvitationMail, Resend}

  @message %{to: "nuria@estudio.es", subject: "Hola", text: "texto", html: "<p>html</p>"}

  setup do
    previous = Application.get_env(:tejente_web, Mail)
    on_exit(fn -> restore(previous) end)
  end

  defp restore(nil), do: Application.delete_env(:tejente_web, Mail)
  defp restore(config), do: Application.put_env(:tejente_web, Mail, config)

  defp configure(extra) do
    base = [
      adapter: Resend,
      api_key: "re_secret_key",
      from: "Red <red@estudio.es>",
      public_url: "https://red.estudio.es/"
    ]

    Application.put_env(:tejente_web, Mail, Keyword.merge(base, extra))
  end

  test "ML1 posts the message to Resend with the bearer key and the sender" do
    test = self()

    configure(
      post: fn url, headers, body ->
        send(test, {:request, url, headers, JSON.decode!(body)})
        {:ok, 200, ~s({"id":"1"})}
      end
    )

    assert :ok = Mail.deliver(@message)
    assert_receive {:request, "https://api.resend.com/emails", headers, body}
    assert {"authorization", "Bearer re_secret_key"} in headers

    assert %{
             "from" => "Red <red@estudio.es>",
             "to" => ["nuria@estudio.es"],
             "subject" => "Hola",
             "text" => "texto",
             "html" => "<p>html</p>"
           } = body
  end

  test "ML1 a refusal or a transport error is a mail failure and the key and address are never logged" do
    configure(post: fn _, _, _ -> {:ok, 422, "bad"} end)
    log = capture_log(fn -> assert {:error, :mail_failed} = Mail.deliver(@message) end)
    refute log =~ "re_secret_key"
    refute log =~ "nuria@estudio.es"

    configure(post: fn _, _, _ -> {:error, :timeout} end)
    log = capture_log(fn -> assert {:error, :mail_failed} = Mail.deliver(@message) end)
    refute log =~ "re_secret_key"
  end

  test "ML1 without configuration mail is unavailable and says so, and the app does not need it" do
    Application.delete_env(:tejente_web, Mail)
    refute Mail.enabled?()
    assert {:error, :mail_unavailable} = Mail.deliver(@message)

    configure([])
    assert Mail.enabled?()
    assert Mail.public_url() == "https://red.estudio.es"
  end

  test "I18N2 the invitation e-mail in English: subject, text, HTML and the date as English writes it" do
    message =
      InvitationMail.build(%{
        email: "nuria@estudio.es",
        network_name: "Estudio",
        actor_id: "nuria",
        link: "https://red.estudio.es/invitations/inv_x_y",
        expires_at: ~U[2026-12-19 10:00:00Z],
        locale: "en"
      })

    assert message.subject == "You are invited to Estudio"
    assert message.text =~ "You have been invited to the Tejente network “Estudio” as “nuria”"
    assert message.text =~ "Dec 19, 2026"
    assert message.html =~ "Join the network"
    assert message.text =~ "https://red.estudio.es/invitations/inv_x_y"
    refute message.text =~ "invitado"
  end

  test "ML1 the invitation e-mail is Spanish, names the network, the link and the expiry, and escapes names" do
    message =
      InvitationMail.build(%{
        email: "nuria@estudio.es",
        network_name: "Estudio <b>&</b> Co",
        actor_id: "nuria",
        link: "https://red.estudio.es/invitations/inv_x_y",
        expires_at: ~U[2026-12-19 10:00:00Z],
        locale: "es"
      })

    assert message.to == "nuria@estudio.es"
    assert message.subject =~ "Te invitan"
    assert message.text =~ "https://red.estudio.es/invitations/inv_x_y"
    assert message.text =~ "19 dic 2026"
    assert message.html =~ "Estudio &lt;b&gt;&amp;&lt;/b&gt; Co"
    refute message.html =~ "<b>&</b>"
  end
end
