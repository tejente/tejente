defmodule TejenteWeb.Mail.RecoveryMail do
  @moduledoc """
  The e-mail with the link to choose a new password (PWR7): plain text and HTML, the link, that it lasts an
  hour and works once, and that it can be ignored, in the language of the recipient (`locale`, I18N2). The
  link is only here and in the mailbox: it is never logged and never put in an event.
  """
  use Gettext, backend: TejenteWeb.Gettext

  alias TejenteWeb.Mail

  @spec build(%{
          required(:to) => String.t(),
          required(:link) => String.t(),
          required(:expires_at) => DateTime.t(),
          optional(:locale) => String.t() | nil
        }) ::
          TejenteWeb.Mail.message()
  def build(%{to: to, link: link} = input) do
    Mail.in_locale(input[:locale], fn ->
      %{
        to: to,
        subject: dgettext("mail", "Choose a new password"),
        text:
          dgettext("mail", "You asked to choose a new password for your account.") <>
            "\n\n" <>
            dgettext(
              "mail",
              "Open this link to choose it (it expires in an hour and works once):"
            ) <>
            "\n#{link}\n\n" <>
            dgettext(
              "mail",
              "When you save it your other sessions will be closed. Your connected agents will keep working."
            ) <>
            "\n" <>
            dgettext(
              "mail",
              "If you did not ask for it, ignore this e-mail: without the link nobody can change your password."
            ) <> "\n",
        html: """
        <p>#{dgettext("mail", "You asked to choose a new password for your account.")}</p>
        <p><a href="#{html(link)}">#{dgettext("mail", "Choose a new password")}</a></p>
        <p>#{dgettext("mail", "The link expires in an hour and works once. When you save it your other sessions will be closed; your connected agents will keep working.")}</p>
        <p>#{dgettext("mail", "If you did not ask for it, <strong>ignore this e-mail</strong>: without the link nobody can change your password.")}</p>
        """
      }
    end)
  end

  defp html(text), do: text |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()
end
