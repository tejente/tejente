defmodule TejenteWeb.Connect.Clients do
  @moduledoc """
  The clients of the screen Conectar (F6b, CN1, CN2): the nine assistants a person may connect, which ways
  each one has to identify (`:oauth` is the e-mail entry, `:key` an API key) and what to install.

  Pure: no Phoenix, no calls. The prose goes through Gettext in the language of the process (I18N3); commands,
  addresses and names of tools stay literal. `install/4` returns `%{where, text, after, confirmed?}`; a line that was not
  checked against the client's documentation or a run carries `confirmed?: false` and the screen says
  "unconfirmed" rather than assert it. Only what is checked here may be marked `true`. Checked against the
  official documentation on 2026-12-17: ChatGPT, Codex, Gemini CLI and VS Code, plus Claude Code and OpenCode
  (the lines the old screen already gave), Cursor's `mcp.json` and the plain address and header. Claude (web)
  stays unconfirmed: the label "Add custom connector" is not in the documentation.
  """
  use Gettext, backend: TejenteWeb.Gettext

  @clients [
    %{id: "claude", label: "Claude", methods: [:oauth]},
    %{id: "chatgpt", label: "ChatGPT", methods: [:oauth]},
    %{id: "claude_code", label: "Claude Code", methods: [:oauth, :key]},
    %{id: "codex", label: "Codex", methods: [:oauth, :key]},
    %{id: "gemini_cli", label: "Gemini CLI", methods: [:oauth, :key]},
    %{id: "cursor", label: "Cursor", methods: [:oauth, :key]},
    %{id: "vscode", label: "VS Code", methods: [:oauth, :key]},
    %{id: "opencode", label: "OpenCode", methods: [:oauth, :key]},
    %{id: "other", label: "Other agent", methods: [:oauth, :key]}
  ]

  @type method :: :oauth | :key
  @type install :: %{
          where: String.t(),
          text: String.t(),
          after: String.t(),
          confirmed?: boolean()
        }

  @doc "The clients, in display order; the label is in the language of the process."
  @spec all() :: [%{id: String.t(), label: String.t(), methods: [method()]}]
  def all, do: Enum.map(@clients, &label/1)

  @doc "The client with this id, or `nil`."
  def get(id) do
    case Enum.find(@clients, &(&1.id == id)) do
      nil -> nil
      client -> label(client)
    end
  end

  defp label(%{id: "other"} = client), do: %{client | label: gettext("Other agent")}
  defp label(client), do: client

  defp term, do: gettext("Paste it in your terminal")
  defp placeholder, do: gettext("<your-key>")

  @doc "The ways this client may identify; empty for an unknown client."
  @spec methods(String.t()) :: [method()]
  def methods(id), do: if(client = get(id), do: client.methods, else: [])

  @doc """
  What to install for a client and a method: `url` is the MCP address of the network, `network` its slug (the connector is named `<network>-network`), `token` the secret of
  a key just created (`nil` leaves the placeholder `<your-key>`). `nil` when the client has no such method.
  """
  @spec install(String.t(), method(), String.t(), String.t() | nil, String.t()) :: install() | nil
  def install(id, method, url, token, network) do
    if method in methods(id), do: build(id, method, url, token || placeholder(), server(network))
  end

  @doc "The name the connector carries in every client: `<network>-network`."
  @spec server(String.t()) :: String.t()
  def server(network), do: network <> "-network"

  defp build("claude", :oauth, url, _token, server),
    do:
      line(
        gettext("Steps in Claude"),
        gettext(
          "Customize › Connectors › Add › Add custom connector\nURL: %{url}\nClick Continue and type Name: %{server}\nChoose OAuth, click Add and then Connect to sign in.",
          url: url,
          server: server
        ),
        gettext(
          "Add it in Claude web or desktop; afterwards you can use it on mobile too. On Team and Enterprise an owner of the organization must add it first."
        ),
        false
      )

  defp build("chatgpt", :oauth, url, _token, server),
    do:
      line(
        gettext("Steps in ChatGPT"),
        gettext(
          "Plugins › + › Add custom MCP server\nName: %{server}\nConnection: %{url}\nAuthentication: OAuth\nCheck \"I understand and want to continue\" › Create as plugin",
          url: url,
          server: server
        ),
        gettext(
          "Only from ChatGPT web; there is no need to turn on developer mode. An administrator creates it on Business and Enterprise/Edu."
        ),
        true
      )

  defp build("claude_code", :oauth, url, _token, server),
    do:
      line(
        term(),
        "claude mcp add --scope user --transport http #{server} \"#{url}\"",
        gettext("Then type /mcp in Claude Code and choose %{server} to sign in.", server: server),
        true
      )

  defp build("claude_code", :key, url, token, server),
    do:
      line(
        term(),
        ~s(claude mcp add --scope user --transport http #{server} "#{url}" --header "Authorization: Bearer #{token}"),
        key_after(token),
        true
      )

  defp build("codex", :oauth, url, _token, server),
    do:
      line(
        term(),
        "codex mcp add #{server} --url #{url}",
        gettext(
          "If Codex does not sign in when you add it, run codex mcp login %{server}; the browser will open to sign in.",
          server: server
        ),
        true
      )

  defp build("codex", :key, url, token, server),
    do:
      line(
        term(),
        "export TEJENTE_TOKEN=#{token}\ncodex mcp add #{server} --url #{url} --bearer-token-env-var TEJENTE_TOKEN",
        gettext(
          "Codex keeps the name of the variable, not the key: TEJENTE_TOKEN must still be defined when Codex starts."
        ) <> " " <> key_after(token),
        true
      )

  defp build("gemini_cli", :oauth, url, _token, server),
    do:
      line(
        term(),
        "gemini mcp add --scope user --transport http #{server} #{url}",
        gettext(
          "Then open Gemini CLI and type /mcp auth %{server}; the browser will open to authorize.",
          server: server
        ),
        true
      )

  defp build("gemini_cli", :key, url, token, server),
    do:
      line(
        term(),
        ~s(gemini mcp add --scope user --transport http --header "Authorization: Bearer #{token}" #{server} #{url}),
        key_after(token),
        true
      )

  defp build("cursor", :oauth, url, _token, server),
    do:
      line(
        gettext("Add it to ~/.cursor/mcp.json"),
        json(%{"mcpServers" => %{server => %{"url" => url}}}),
        gettext("Cursor will ask you to sign in the first time you use it."),
        true
      )

  defp build("cursor", :key, url, token, server),
    do:
      line(
        gettext("Add it to ~/.cursor/mcp.json"),
        json(%{"mcpServers" => %{server => %{"url" => url, "headers" => bearer(token)}}}),
        key_after(token),
        true
      )

  defp build("vscode", :oauth, url, _token, server),
    do:
      line(
        gettext("In VS Code, with Copilot as the target, run MCP: Add Server"),
        gettext(
          "Type: HTTP (HTTP or Server-Sent Events)\nURL: %{url}\nID: %{server}\nSave to: Global › Copilot Global",
          url: url,
          server: server
        ),
        gettext("Complete the authorization when VS Code asks for it."),
        true
      )

  defp build("vscode", :key, url, token, server),
    do:
      line(
        gettext("In VS Code, with Copilot as the target, run MCP: Add Server"),
        gettext(
          "Type: HTTP (HTTP or Server-Sent Events)\nURL: %{url}\nID: %{server}\nSave to: Global › Copilot Global",
          url: url,
          server: server
        ) <>
          "\n\nexport TEJENTE_TOKEN=#{token}\n\"headers\": {\"Authorization\": \"Bearer ${TEJENTE_TOKEN}\"}",
        gettext(
          "Add that headers line to the configuration of the server and define TEJENTE_TOKEN in the environment of VS Code."
        ) <> " " <> key_after(token),
        true
      )

  defp build("opencode", :oauth, url, _token, server),
    do:
      line(
        gettext("Add it to opencode.json"),
        json(%{"mcp" => %{server => %{"type" => "remote", "url" => url, "enabled" => true}}}),
        gettext("Then run opencode mcp auth %{server}.", server: server),
        true
      )

  defp build("opencode", :key, url, token, server),
    do:
      line(
        gettext("Add it to opencode.json"),
        json(%{
          "mcp" => %{
            server => %{
              "type" => "remote",
              "url" => url,
              "headers" => bearer(token),
              "enabled" => true
            }
          }
        }),
        key_after(token),
        true
      )

  defp build("other", :oauth, url, _token, _server),
    do:
      line(
        gettext("Address of the connector"),
        url,
        gettext("Any agent compatible with MCP over HTTP and OAuth."),
        true
      )

  defp build("other", :key, url, token, _server),
    do:
      line(
        gettext("Address and header"),
        url <> "\nAuthorization: Bearer " <> token,
        key_after(token),
        true
      )

  defp line(where, text, after_text, confirmed?),
    do: %{where: where, text: text, after: after_text, confirmed?: confirmed?}

  defp bearer(token), do: %{"Authorization" => "Bearer #{token}"}

  defp json(map, pretty \\ true), do: Jason.encode!(map, pretty: pretty)

  defp key_after(token) do
    if token == placeholder(),
      do:
        gettext("Create the key and it will appear here instead of %{placeholder}.",
          placeholder: placeholder()
        ),
      else:
        gettext(
          "It already carries your key. Do not paste it in shared places or in the repository."
        )
  end
end
