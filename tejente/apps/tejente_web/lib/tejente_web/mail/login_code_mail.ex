defmodule TejenteWeb.Mail.LoginCodeMail do
  @moduledoc """
  The e-mail with the six-digit code to sign in (CL8): plain text and HTML, the code, that it lasts
  10 minutes and works once, and that it can be ignored, in the language of the recipient (`locale`, I18N2).
  The code is only here and in the mailbox: it is never logged and never put in an event.
  """
  use Gettext, backend: TejenteWeb.Gettext

  alias TejenteWeb.Mail

  @spec build(%{
          required(:to) => String.t(),
          required(:code) => String.t(),
          required(:expires_at) => DateTime.t(),
          optional(:locale) => String.t() | nil
        }) ::
          TejenteWeb.Mail.message()
  def build(%{to: to, code: code} = input) do
    Mail.in_locale(input[:locale], fn ->
      %{
        to: to,
        subject: dgettext("mail", "Your code to sign in: %{code}", code: code),
        text:
          dgettext("mail", "You asked to sign in with a code.") <>
            "\n\n" <>
            dgettext("mail", "Your code: %{code}", code: code) <>
            "\n\n" <>
            dgettext(
              "mail",
              "Type it on the sign-in page within the next 10 minutes. It works once."
            ) <>
            "\n" <>
            dgettext(
              "mail",
              "If you did not ask for it, ignore this e-mail: without the code nobody can enter your account."
            ) <> "\n",
        html: """
        <p>#{dgettext("mail", "You asked to sign in with a code.")}</p>
        <p style="font-size:2rem;letter-spacing:.3em;font-family:monospace"><strong>#{html(code)}</strong></p>
        <p>#{dgettext("mail", "Type it on the sign-in page within the next 10 minutes. It works once.")}</p>
        <p>#{dgettext("mail", "If you did not ask for it, <strong>ignore this e-mail</strong>: without the code nobody can enter your account.")}</p>
        """
      }
    end)
  end

  defp html(text), do: text |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()
end
