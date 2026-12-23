defmodule TejenteWeb.Mail.TestMail do
  @moduledoc "The mail the system check of the onboarding sends to the instance account (ON39)."
  use Gettext, backend: TejenteWeb.Gettext

  @spec build(String.t()) :: TejenteWeb.Mail.message()
  def build(to) do
    body =
      dgettext(
        "mail",
        "This is the test mail of the system check of Tejente. If you read it, the mail works."
      )

    %{
      to: to,
      subject: dgettext("mail", "Tejente: test mail"),
      text: body <> "\n",
      html: "<p>#{body |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()}</p>\n"
    }
  end
end
