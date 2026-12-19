defmodule TejenteWeb.Mail.RecoveryMailTest do
  @moduledoc "PWR7: the e-mail of the recovery link says what it is and that it can be ignored."
  use ExUnit.Case, async: true

  alias TejenteWeb.Mail.RecoveryMail

  test "PWR7 it carries the link, says it lasts an hour and can be ignored, in text and HTML" do
    mail =
      RecoveryMail.build(%{
        to: "laura@example.com",
        link: "http://localhost/password/reset?token=abc_DEF-123",
        expires_at: DateTime.add(DateTime.utc_now(), 3600, :second),
        locale: "es"
      })

    assert mail.to == "laura@example.com"
    assert mail.subject == "Elige una contraseña nueva"
    assert mail.text =~ "http://localhost/password/reset?token=abc_DEF-123"
    assert mail.html =~ ~s(href="http://localhost/password/reset?token=abc_DEF-123")
    assert mail.text =~ "una hora"
    assert mail.text =~ "un solo uso"
    assert mail.text =~ "ignora este correo"
    assert mail.html =~ "una hora"
  end

  test "I18N2 the same mail in English: subject, text and HTML" do
    mail =
      RecoveryMail.build(%{
        to: "laura@example.com",
        link: "http://localhost/password/reset?token=abc_DEF-123",
        expires_at: DateTime.add(DateTime.utc_now(), 3600, :second),
        locale: "en"
      })

    assert mail.subject == "Choose a new password"
    assert mail.text =~ "an hour"
    assert mail.text =~ "works once"
    assert mail.text =~ "ignore this e-mail"
    assert mail.html =~ "ignore this e-mail"
    refute mail.text =~ "contraseña"
    assert mail.text =~ "http://localhost/password/reset?token=abc_DEF-123"
  end

  test "I18N2 building a mail in another language leaves the language of the process as it was" do
    Gettext.put_locale(TejenteWeb.Gettext, "en")

    RecoveryMail.build(%{
      to: "a@b.es",
      link: "http://x",
      expires_at: DateTime.utc_now(),
      locale: "es"
    })

    assert Gettext.get_locale(TejenteWeb.Gettext) == "en"
  end

  test "PWR7 a link cannot inject markup" do
    mail =
      RecoveryMail.build(%{
        to: "laura@example.com",
        link: ~s(http://x/"><script>1</script>),
        expires_at: DateTime.utc_now()
      })

    refute mail.html =~ "<script>"
  end
end
