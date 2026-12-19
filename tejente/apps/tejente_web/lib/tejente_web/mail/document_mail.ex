defmodule TejenteWeb.Mail.DocumentMail do
  @moduledoc """
  The e-mail that says a document was shared (CU12): title, area and who, never content. Written in the
  language of the recipient (`locale`, I18N2).
  """
  use Gettext, backend: TejenteWeb.Gettext

  alias TejenteWeb.Mail

  @spec build(map()) :: TejenteWeb.Mail.message()
  def build(
        %{email: email, network_name: network, title: title, area: area, by: by, link: link} =
          input
      ) do
    Mail.in_locale(input[:locale], fn ->
      %{
        to: email,
        subject:
          dgettext("mail", "%{by} shared a document with you in %{network}",
            by: by,
            network: network
          ),
        text:
          dgettext(
            "mail",
            "%{by} shared “%{title}” (area %{area}) with you in the network “%{network}”.",
            by: by,
            title: title,
            area: area,
            network: network
          ) <>
            "\n\n" <>
            dgettext("mail", "Open it here after signing in:") <> "\n#{link}\n",
        html: """
        <p>#{dgettext("mail", "<strong>%{by}</strong> shared <strong>%{title}</strong> (area %{area}) with you in the network “%{network}”.", by: html(by), title: html(title), area: html(area), network: html(network))}</p>
        <p><a href="#{html(link)}">#{dgettext("mail", "View the document")}</a></p>
        """
      }
    end)
  end

  defp html(text), do: text |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()
end
