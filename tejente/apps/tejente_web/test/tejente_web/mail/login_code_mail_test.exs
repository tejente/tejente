defmodule TejenteWeb.Mail.LoginCodeMailTest do
  @moduledoc "CL8: the e-mail of the sign-in code says what it is and that it can be ignored."
  use ExUnit.Case, async: true

  alias TejenteWeb.Mail.LoginCodeMail

  test "CL8 it carries the code, says it lasts ten minutes and can be ignored, in text and HTML" do
    mail =
      LoginCodeMail.build(%{
        to: "laura@example.com",
        code: "048213",
        expires_at: DateTime.add(DateTime.utc_now(), 600, :second),
        locale: "es"
      })

    assert mail.to == "laura@example.com"
    assert mail.subject == "Tu código para entrar: 048213"
    assert mail.text =~ "048213"
    assert mail.html =~ "048213"
    assert mail.text =~ "10 minutos"
    assert mail.text =~ "una sola vez"
    assert mail.text =~ "ignora este correo"
    assert mail.html =~ "10 minutos"
  end

  test "I18N2 the same mail in English: subject, text and HTML" do
    mail =
      LoginCodeMail.build(%{
        to: "laura@example.com",
        code: "048213",
        expires_at: DateTime.add(DateTime.utc_now(), 600, :second),
        locale: "en"
      })

    assert mail.subject == "Your code to sign in: 048213"
    assert mail.text =~ "048213" and mail.html =~ "048213"
    assert mail.text =~ "10 minutes"
    assert mail.text =~ "works once"
    assert mail.text =~ "ignore this e-mail"
    assert mail.html =~ "10 minutes"
    refute mail.text =~ "código"
  end

  test "CL8 deliver_later hands the message to the adapter outside the caller and never raises" do
    previous = Application.get_env(:tejente_web, TejenteWeb.Mail)

    defmodule Raising do
      @moduledoc false
      @behaviour TejenteWeb.Mail
      @impl true
      def deliver(_message, _config), do: raise("boom")
    end

    Application.put_env(:tejente_web, TejenteWeb.Mail, adapter: Raising)

    on_exit(fn ->
      Application.put_env(:tejente_web, TejenteWeb.Mail, previous || [])
    end)

    assert :ok =
             TejenteWeb.Mail.deliver_later(%{
               to: "a@b.es",
               subject: "s",
               text: "t",
               html: "h"
             })
  end
end
