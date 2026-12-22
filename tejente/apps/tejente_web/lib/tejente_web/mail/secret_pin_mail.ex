defmodule TejenteWeb.Mail.SecretPinMail do
  @moduledoc """
  The e-mail with the PIN that opens a one-time secret (OS7): who sent it, from the account, and the PIN.
  Never the link (the server does not have its key) nor the subject, which is the sender's own words. The PIN
  is only here and in the mailbox: it is never logged and never put in an event.
  """
  use Gettext, backend: TejenteWeb.Gettext

  alias TejenteWeb.Mail

  @spec build(%{
          required(:to) => String.t(),
          required(:pin) => String.t(),
          required(:sender) => %{name: String.t(), email: String.t(), network_name: String.t()},
          optional(:locale) => String.t() | nil
        }) :: TejenteWeb.Mail.message()
  def build(%{to: to, pin: pin, sender: sender} = input) do
    Mail.in_locale(input[:locale], fn ->
      intro =
        dgettext(
          "mail",
          "%{name} (%{email}), of the network %{network}, has sent you a secret you can read once. Your PIN is:",
          name: sender.name,
          email: sender.email,
          network: sender.network_name
        )

      footer =
        dgettext(
          "mail",
          "The PIN lasts 10 minutes. Type it on the page of the link you were given. If you were not expecting this, ignore this message."
        )

      %{
        to: to,
        subject: dgettext("mail", "Your PIN to read a secret"),
        text: intro <> "\n\n" <> pin <> "\n\n" <> footer <> "\n",
        html: """
        <p>#{h(intro)}</p>
        <p style="font-size:28px;font-weight:bold;letter-spacing:6px">#{h(pin)}</p>
        <p>#{h(footer)}</p>
        """
      }
    end)
  end

  defp h(text), do: text |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()
end
