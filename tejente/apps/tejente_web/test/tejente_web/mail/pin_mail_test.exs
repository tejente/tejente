defmodule TejenteWeb.Mail.PinMailTest do
  @moduledoc "OA2, OA4 (request 12): the mail of the PIN says what is being authorized, honestly."
  use ExUnit.Case, async: true

  alias TejenteWeb.Mail.PinMail

  defp delivery(overrides \\ %{}) do
    Map.merge(
      %{
        to: "laura@example.com",
        pin: "482910",
        expires_at: DateTime.add(DateTime.utc_now(), 600, :second),
        network: "red-de-pruebas",
        client_name: "Muse",
        scopes: ["read", "write", "net:red-de-pruebas"],
        locale: "es"
      },
      overrides
    )
  end

  test "OA4 it names the agent as self-declared, the network and the permissions in words" do
    mail = PinMail.build(delivery())

    assert mail.to == "laura@example.com"
    assert mail.subject =~ "red-de-pruebas"
    assert mail.text =~ "dice ser «Muse»"
    assert mail.text =~ "red-de-pruebas"
    assert mail.text =~ "leer; proponer, enlazar"
    refute mail.text =~ "net:"
    assert mail.text =~ "482910" and mail.html =~ "482910"
    assert mail.text =~ "ignora este correo"
    assert mail.text =~ "nadie lo ha comprobado"
    assert mail.text =~ "10 minutos"
  end

  test "I18N2 the same mail in English: the agent as self-declared, the permissions in words" do
    mail = PinMail.build(delivery(%{locale: "en"}))

    assert mail.subject == "Your PIN to connect an agent to red-de-pruebas"
    assert mail.text =~ "says it is “Muse”"
    assert mail.text =~ "read; propose, link"
    assert mail.text =~ "482910" and mail.html =~ "482910"
    assert mail.text =~ "ignore this e-mail"
    assert mail.text =~ "nobody has checked it"
    assert mail.text =~ "10 minutes"
    refute mail.text =~ "dice ser"
  end

  test "OA4 admin is said as what it is, and the agent's name cannot inject markup" do
    mail = PinMail.build(delivery(%{scopes: ["read", "admin"], client_name: "<b>Muse</b>"}))
    assert mail.text =~ "administrar la red"
    refute mail.html =~ "<b>Muse</b>"
    assert mail.html =~ "&lt;b&gt;Muse&lt;/b&gt;"
  end
end
