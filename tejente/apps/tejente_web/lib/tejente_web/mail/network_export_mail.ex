defmodule TejenteWeb.Mail.NetworkExportMail do
  @moduledoc """
  Tells an administrator that another one asked for the export of the whole network (NX11), in the language of
  the one who gets it. No content of the network and no link.
  """
  use Gettext, backend: TejenteWeb.Gettext

  alias TejenteWeb.Mail

  @spec build(%{
          required(:email) => String.t(),
          required(:network_name) => String.t(),
          required(:requested_by) => String.t(),
          optional(:locale) => String.t() | nil
        }) :: Mail.message()
  def build(%{email: email, network_name: network, requested_by: who} = input) do
    Mail.in_locale(input[:locale], fn ->
      lines = [
        dgettext(
          "mail",
          "%{who} asked for the export of the whole network “%{network}”: its knowledge, its files and its members.",
          who: who,
          network: network
        ),
        dgettext(
          "mail",
          "Every administrator of the network can download it for seven days, and the admin log records each download."
        ),
        dgettext("mail", "You have nothing to do. If you did not expect it, talk to that person.")
      ]

      %{
        to: email,
        subject: dgettext("mail", "An export of “%{network}” was asked for", network: network),
        text: Enum.join(lines, "\n\n") <> "\n",
        html: Enum.map_join(lines, "\n", &"<p>#{html(&1)}</p>") <> "\n"
      }
    end)
  end

  defp html(text), do: text |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()
end
