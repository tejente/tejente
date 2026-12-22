defmodule TejenteWeb.Mcp.Definitions.Secret do
  @moduledoc """
  The `secret` tool: what a client is told about it (ADR-096).

  One tool, one intention: asking somebody for a secret without ever holding it (ADR-104). `action` says which.
  """
  import TejenteWeb.Mcp.Definitions.{Entry, Fields}

  def schema do
    obj(
      %{
        action: enum(~w(request list cancel)),
        subject:
          str(%{
            description:
              "request: what you ask for, one line. Whoever opens the paste link reads it. Never put a secret in it."
          }),
        email:
          str(%{
            maxLength: 254,
            description:
              "request: the e-mail of who must paste it. Required when the server sends mail (they " <>
                "confirm with a PIN sent there); optional when it does not."
          }),
        hours:
          int(1, 168, %{
            description: "request: how long it can be pasted and read. Default 24."
          }),
        secretId: id(),
        limit: int(1, 100, %{description: "list: default 20."}),
        cursor: id()
      },
      ["action"]
    )
  end

  def description do
    "Ask somebody for a password or a key, for the person you act for. A secret is never sent or read " <>
      "through this tool: you only get a link to paste it, and only that person reads it, signed in on " <>
      "the web screen Secrets. Actions: request (subject; email of who must paste, required when the " <>
      "server sends mail; hours: answers " <>
      "pasteUrl and expiresAt, once; give the link to the person you work for or to who must paste it, " <>
      "the server does not send it), list (their requests and sends: state, subject, dates and the other " <>
      "person, no links and no content; limit and cursor) and cancel (secretId: a send not collected or a " <>
      "request nobody has pasted). Never ask anybody to write a secret to you, in a chat or in a tool."
  end

  def help do
    many(
      "Ask somebody for a secret. A secret is never sent or read through this tool: the person pastes it " <>
        "on a page and only your person reads it, once, signed in on the web.",
      "action",
      [
        act(
          "request",
          "A new paste link. It is answered only now: the server keeps no copy of it. email is required " <>
            "when the server sends mail.",
          ~w(action subject),
          ~w(email hours),
          %{
            "action" => "request",
            "subject" => "Password of the office router",
            "email" => "guest@example.com"
          }
        ),
        act(
          "list",
          "Their requests and sends, newest first, with their state.",
          ["action"],
          ~w(limit cursor),
          %{"action" => "list"}
        ),
        act(
          "cancel",
          "Destroy a send nobody has collected or a request nobody has pasted.",
          ~w(action secretId),
          [],
          %{"action" => "cancel", "secretId" => "secretreq_<id>"}
        )
      ],
      rules: [
        "A secret is never sent or read through this tool. To send one, the person uses the web screen " <>
          "Secrets (/n/<network>/secrets).",
        "The server does not send the paste link: hand it over yourself.",
        "Without e-mail on the installation there is no PIN and who pastes is not verified.",
        "A request somebody already pasted is read, or cancelled, only by the person on the web."
      ],
      errors: [
        {"No answer yet", "list shows waiting until somebody pastes, then pasted."},
        {"No vault key", "The server cannot keep a requested secret: the administrator sets it."}
      ],
      see_also: ["custody"]
    )
  end
end
