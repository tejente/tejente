defmodule TejenteWeb.Mail.RoleExpiredMail do
  @moduledoc """
  The e-mail that tells a member a role assignment expired (SPRINT-030): the role and the network, in
  the language of the recipient (`locale`, I18N2). It carries no token and no internal detail.
  """
  use Gettext, backend: TejenteWeb.Gettext

  alias TejenteWeb.Mail

  @spec build(%{
          required(:email) => String.t(),
          required(:network_name) => String.t(),
          required(:role) => String.t(),
          optional(:locale) => String.t() | nil
        }) :: TejenteWeb.Mail.message()
  def build(%{email: email, network_name: network, role: role} = input) do
    Mail.in_locale(input[:locale], fn ->
      %{
        to: email,
        subject:
          dgettext("mail", "Your role %{role} has expired in %{network}",
            role: role,
            network: network
          ),
        text:
          dgettext(
            "mail",
            "Your role “%{role}” has expired in the network “%{network}”: it no longer applies. If you need it back, ask an admin to grant it again.",
            role: role,
            network: network
          ) <> "\n",
        html: """
        <p>#{dgettext("mail", "Your role <strong>%{role}</strong> has expired in the network “%{network}”: it no longer applies. If you need it back, ask an admin to grant it again.", role: html(role), network: html(network))}</p>
        """
      }
    end)
  end

  defp html(text), do: text |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()
end
