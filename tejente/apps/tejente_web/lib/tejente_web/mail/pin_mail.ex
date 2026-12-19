defmodule TejenteWeb.Mail.PinMail do
  @moduledoc """
  The e-mail with the PIN of the OAuth door (OA2, OA4), in the language of the recipient (`locale`, I18N2). It says what is being authorized — an agent that
  **says it is** such a one, the network and the permissions — because the name is whatever the agent
  declared and nobody has verified it. The PIN is only here and in the head of the person: it is never
  logged and never put in an event.
  """

  use Gettext, backend: TejenteWeb.Gettext

  alias TejenteWeb.Mail

  @spec build(map()) :: TejenteWeb.Mail.message()
  def build(
        %{to: to, pin: pin, expires_at: expires_at, network: network, client_name: client} = d
      ) do
    Mail.in_locale(d[:locale], fn ->
      minutes = max(1, div(DateTime.diff(expires_at, DateTime.utc_now()), 60) + 1)
      permissions = permissions(d[:scopes] || [])

      %{
        to: to,
        subject: dgettext("mail", "Your PIN to connect an agent to %{network}", network: network),
        text:
          dgettext(
            "mail",
            "An agent that says it is “%{client}” wants to connect to the network “%{network}” as you.",
            client: client,
            network: network
          ) <>
            "\n" <>
            dgettext("mail", "Permissions it asks for: %{permissions}.", permissions: permissions) <>
            "\n\n" <>
            dgettext("mail", "Your PIN: %{pin}", pin: pin) <>
            "\n\n" <>
            minutes_sentence(minutes) <>
            "\n" <>
            dgettext(
              "mail",
              "If you did not start this connection, ignore this e-mail: without the PIN nobody can complete it."
            ) <>
            "\n" <>
            dgettext("mail", "The agent declared its own name; nobody has checked it.") <> "\n",
        html: """
        <p>#{dgettext("mail", "An agent that <strong>says it is “%{client}”</strong> wants to connect to the network <strong>%{network}</strong> as you.", client: html(client), network: html(network))}</p>
        <p>#{dgettext("mail", "Permissions it asks for: %{permissions}.", permissions: html(permissions))}</p>
        <p style="font-size:2rem;letter-spacing:.3em;font-family:monospace"><strong>#{html(pin)}</strong></p>
        <p>#{minutes_sentence(minutes)}</p>
        <p>#{dgettext("mail", "If you did not start this connection, <strong>ignore this e-mail</strong>: without the PIN nobody can complete it.")}
        #{dgettext("mail", "The agent declared its own name; nobody has checked it.")}</p>
        """
      }
    end)
  end

  defp minutes_sentence(minutes) do
    dngettext(
      "mail",
      "Type it on the connection page within the next %{count} minute. It works once.",
      "Type it on the connection page within the next %{count} minutes. It works once.",
      minutes
    )
  end

  defp permissions(scopes) do
    scopes
    |> Enum.reject(&String.starts_with?(&1, "net:"))
    |> Enum.map_join("; ", &scope_words/1)
  end

  defp scope_words("read"), do: dgettext("mail", "read")

  defp scope_words("write"),
    do: dgettext("mail", "propose, link, dispute, ingest and report gaps")

  defp scope_words("decide"), do: dgettext("mail", "approve, reject and archive")
  defp scope_words("admin"), do: dgettext("mail", "administer the network")
  defp scope_words(other), do: other

  defp html(text), do: text |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()
end
