defmodule TejenteWeb.ErrorJSON do
  @moduledoc """
  This module is invoked by your endpoint in case of errors on JSON requests.

  See config/config.exs.
  """

  # If you want to customize a particular status code,
  # you may add your own clauses, such as:
  #
  # def render("500.json", _assigns) do
  #   %{errors: %{detail: "Internal Server Error"}}
  # end

  # By default, Phoenix returns the status message from
  # the template name. For example, "404.json" becomes
  # "Not Found".
  # AUTH8: malformed JSON sent to the MCP endpoint gets a JSON-RPC parse error
  def render("400.json", %{
        conn: %Plug.Conn{request_path: "/n/" <> path},
        reason: %Plug.Parsers.ParseError{}
      })
      when is_binary(path) do
    if String.ends_with?(path, "/mcp"),
      do: %{jsonrpc: "2.0", id: nil, error: %{code: -32_700, message: "Parse error"}},
      else: %{errors: %{detail: "Bad Request"}}
  end

  def render(template, _assigns) do
    %{errors: %{detail: Phoenix.Controller.status_message_from_template(template)}}
  end
end
