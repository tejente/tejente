defmodule TejenteWeb.Mail.SecretPinMail do
  @moduledoc """
  The e-mail with the PIN of a one-time secret: to collect one (OS7) or to paste one somebody asks for (OS23).
  Who it is from, out of the account, and the PIN. Never the link nor the subject, which is their own words.
  The PIN is only here and in the mailbox: it is never logged and never put in an event.
  """
  use Gettext, backend: TejenteWeb.Gettext

  alias TejenteWeb.Mail

  @spec build(%{
          required(:to) => String.t(),
          required(:pin) => String.t(),
          required(:sender) => %{name: String.t(), email: String.t(), network_name: String.t()},
          optional(:asking) => boolean(),
          optional(:locale) => String.t() | nil
        }) :: TejenteWeb.Mail.message()
  def build(%{to: to, pin: pin, sender: sender} = input) do
    Mail.in_locale(input[:locale], fn ->
      {intro, subject} = words(input[:asking] == true, sender)

      footer =
        dgettext(
          "mail",
          "The PIN lasts 10 minutes. Type it on the page of the link you were given. If you were not expecting this, ignore this message."
        )

      %{
        to: to,
        subject: subject,
        text: intro <> "\n\n" <> pin <> "\n\n" <> footer <> "\n",
        html: """
        <p>#{h(intro)}</p>
        <p style="font-size:28px;font-weight:bold;letter-spacing:6px">#{h(pin)}</p>
        <p>#{h(footer)}</p>
        """
      }
    end)
  end

  defp words(false, sender) do
    {dgettext(
       "mail",
       "%{name} (%{email}), of the network %{network}, has sent you a secret you can read once. Your PIN is:",
       name: sender.name,
       email: sender.email,
       network: sender.network_name
     ), dgettext("mail", "Your PIN to read a secret")}
  end

  defp words(true, sender) do
    {dgettext(
       "mail",
       "%{name} (%{email}), of the network %{network}, asks you to send them a secret. Your PIN is:",
       name: sender.name,
       email: sender.email,
       network: sender.network_name
     ), dgettext("mail", "Your PIN to send a secret")}
  end

  defp h(text), do: text |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()
end
