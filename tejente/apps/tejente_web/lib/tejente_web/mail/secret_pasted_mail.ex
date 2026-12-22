defmodule TejenteWeb.Mail.SecretPastedMail do
  @moduledoc """
  Tells who asked for a secret that somebody pasted it (OS28). Nothing of the secret, no link to the paste page,
  no subject: they read it signed in, on the Secrets screen.
  """
  use Gettext, backend: TejenteWeb.Gettext

  alias TejenteWeb.Mail

  @spec build(%{
          required(:to) => String.t(),
          required(:network_name) => String.t(),
          optional(:locale) => String.t() | nil
        }) :: TejenteWeb.Mail.message()
  def build(%{to: to, network_name: network} = input) do
    Mail.in_locale(input[:locale], fn ->
      text =
        dgettext(
          "mail",
          "The secret you asked for in the network %{network} has been pasted. Sign in and open Secrets to read it. It can be read once.",
          network: network
        )

      %{
        to: to,
        subject: dgettext("mail", "The secret you asked for is there"),
        text: text <> "\n",
        html: "<p>#{h(text)}</p>"
      }
    end)
  end

  defp h(text), do: text |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()
end
