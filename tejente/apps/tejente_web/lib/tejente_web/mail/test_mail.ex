defmodule TejenteWeb.Mail.TestMail do
  @moduledoc """
  The test mail to the instance account: of the system check of the onboarding (ON39) or of the E-mail page
  of the settings of the instance (ML4), or of the mail of a network to its administrator (ML6).
  """
  use Gettext, backend: TejenteWeb.Gettext

  @spec build(String.t(), :system_check | :settings | {:network, String.t()}) ::
          TejenteWeb.Mail.message()
  def build(to, origin \\ :system_check) do
    body = body(origin)

    %{
      to: to,
      subject: dgettext("mail", "Tejente: test mail"),
      text: body <> "\n",
      html: "<p>#{body |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()}</p>\n"
    }
  end

  defp body(:system_check) do
    dgettext(
      "mail",
      "This is the test mail of the system check of Tejente. If you read it, the mail works."
    )
  end

  defp body({:network, name}) do
    dgettext(
      "mail",
      "This is the test mail of the mail of the network “%{network}” in Tejente. If you read it, the mail works.",
      network: name
    )
  end

  defp body(:settings) do
    dgettext(
      "mail",
      "This is the test mail you asked for in the settings of Tejente. If you read it, the mail works."
    )
  end
end
