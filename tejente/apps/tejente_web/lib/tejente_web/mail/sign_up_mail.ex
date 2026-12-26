defmodule TejenteWeb.Mail.SignUpMail do
  @moduledoc """
  What reaches whoever asks to register (OR7), in the language of the page: the code that confirms the address, or,
  when it already has an account, a message that says so. The page says neither. Never logged; the code is never in
  the subject.
  """
  use Gettext, backend: TejenteWeb.Gettext

  @spec build(%{required(:to) => String.t(), required(:code) => String.t() | nil}, String.t()) ::
          TejenteWeb.Mail.message()
  def build(%{to: to, code: nil}, log_in_url) do
    known =
      dgettext(
        "mail",
        "Somebody is creating an account in Tejente with this e-mail, which already has one."
      )

    sign_in = dgettext("mail", "Sign in, or recover your password, here: %{url}", url: log_in_url)
    ignore = dgettext("mail", "If it was not you, ignore this e-mail: nothing has changed.")

    message(to, dgettext("mail", "Tejente: you already have an account"), [known, sign_in, ignore])
  end

  def build(%{to: to, code: code}, _log_in_url) do
    intro = dgettext("mail", "You are creating an account in Tejente with this e-mail.")
    your_code = dgettext("mail", "Your code: %{code}", code: code)
    lasts = dgettext("mail", "Type it on the page within the next 10 minutes. It works once.")
    ignore = dgettext("mail", "If you were not expecting it, ignore this e-mail.")

    message(to, dgettext("mail", "Tejente: your code to confirm the e-mail"), [
      intro,
      your_code,
      lasts,
      ignore
    ])
  end

  defp message(to, subject, lines) do
    %{
      to: to,
      subject: subject,
      text: Enum.join(lines, "\n\n") <> "\n",
      html: Enum.map_join(lines, "\n", &"<p>#{html(&1)}</p>") <> "\n"
    }
  end

  defp html(text), do: text |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()
end
