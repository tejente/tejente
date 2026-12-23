defmodule TejenteWeb.Mail.EmailCodeMail do
  @moduledoc """
  The e-mail with the six-digit code that confirms the e-mail of the first administrator (ON37), in the
  language of the page. The code is only here and in the mailbox: never logged, never in the subject.
  """
  use Gettext, backend: TejenteWeb.Gettext

  @spec build(%{required(:to) => String.t(), required(:code) => String.t()}) ::
          TejenteWeb.Mail.message()
  def build(%{to: to, code: code}) do
    intro =
      dgettext("mail", "An administrator account is being created in Tejente with this e-mail.")

    lasts = dgettext("mail", "Type it on the page within the next 10 minutes. It works once.")
    ignore = dgettext("mail", "If you were not expecting it, ignore this e-mail.")

    %{
      to: to,
      subject: dgettext("mail", "Tejente: your code to confirm the e-mail"),
      text:
        intro <>
          "\n\n" <>
          dgettext("mail", "Your code: %{code}", code: code) <>
          "\n\n" <> lasts <> "\n" <> ignore <> "\n",
      html: """
      <p>#{html(intro)}</p>
      <p style="font-size:2rem;letter-spacing:.3em;font-family:monospace"><strong>#{html(code)}</strong></p>
      <p>#{html(lasts)}</p>
      <p>#{html(ignore)}</p>
      """
    }
  end

  defp html(text), do: text |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()
end
