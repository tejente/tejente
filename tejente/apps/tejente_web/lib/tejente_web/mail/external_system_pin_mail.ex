defmodule TejenteWeb.Mail.ExternalSystemPinMail do
  @moduledoc """
  The e-mail with the PIN that confirms an external system (XS3): the network, the system and the host of its
  address, never the whole address or the secret. The PIN is only here and in the mailbox.
  """
  use Gettext, backend: TejenteWeb.Gettext

  alias TejenteWeb.Mail

  @spec build(%{
          required(:to) => String.t(),
          required(:pin) => String.t(),
          required(:network_name) => String.t(),
          required(:system_name) => String.t(),
          required(:host) => String.t() | nil,
          optional(:locale) => String.t() | nil
        }) :: Mail.message()
  def build(%{to: to, pin: pin} = input) do
    Mail.in_locale(input[:locale], fn ->
      intro =
        dgettext(
          "mail",
          "In the network %{network}, the external system “%{system}” at %{host} is waiting to be confirmed. Your PIN is:",
          network: input.network_name,
          system: input.system_name,
          host: input.host
        )

      footer =
        dgettext(
          "mail",
          "The PIN lasts 10 minutes. Type it on the page of the system. If you were not expecting this, do not type it anywhere and check the external systems of the network."
        )

      %{
        to: to,
        subject: dgettext("mail", "Your PIN to confirm an external system"),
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
