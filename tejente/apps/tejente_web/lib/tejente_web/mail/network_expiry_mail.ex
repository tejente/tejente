defmodule TejenteWeb.Mail.NetworkExpiryMail do
  @moduledoc """
  The notice that a network is going to be deleted (OR13), in the language of the administrator who gets it,
  with the address where they export it before that day (NX16).
  """
  use Gettext, backend: TejenteWeb.Gettext

  alias TejenteWeb.{Format, Mail}

  @spec build(%{
          required(:email) => String.t(),
          required(:network) => String.t(),
          required(:network_name) => String.t(),
          required(:ends_at) => DateTime.t(),
          optional(:locale) => String.t() | nil
        }) :: Mail.message()
  def build(%{email: email, network_name: network, ends_at: ends_at} = input) do
    Mail.in_locale(input[:locale], fn ->
      day = Format.date(ends_at)

      lines = [
        dgettext(
          "mail",
          "The network “%{network}” will be deleted on %{day}, with all its knowledge and its files. It cannot be undone.",
          network: network,
          day: day
        ),
        dgettext(
          "mail",
          "The account that created it is deleted too, unless it belongs to another network."
        ),
        dgettext("mail", "To keep what is in it, export your network before that day: %{url}",
          url: export_url(input.network)
        ),
        dgettext("mail", "If you need more time, ask whoever runs this Tejente before that day.")
      ]

      %{
        to: email,
        subject:
          dgettext("mail", "“%{network}” will be deleted on %{day}", network: network, day: day),
        text: Enum.join(lines, "\n\n") <> "\n",
        html: Enum.map_join(lines, "\n", &"<p>#{html(&1)}</p>") <> "\n"
      }
    end)
  end

  defp export_url(network) do
    base =
      if Mail.public_url() == "", do: TejenteWeb.Endpoint.url(), else: Mail.public_url()

    base <> "/n/" <> network <> "/settings/export"
  end

  defp html(text), do: text |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()
end
