defmodule TejenteWeb.OAuth.Pages do
  @moduledoc """
  The three pages of the e-mail + PIN door and its error page (request 12): plain HTML, light theme, no
  script, no external resource. Everything the agent declared (its name, the network) is escaped and said
  as self-declared. The pages carry the signed state of the request in hidden fields, never a token.
  """
  use Gettext, backend: TejenteWeb.Gettext

  @doc "Step 1: the e-mail."
  def email(%{} = req, signed, csrf, error \\ nil) do
    layout(gettext("Connect an agent"), """
    #{header(req)}
    #{error_box(error)}
    <form method="post" action="/oauth/authorize/email">
      #{hidden(csrf, signed)}
      <label for="email">#{gettext("Your e-mail in this network")}</label>
      <input id="email" name="email" type="email" autocomplete="email" required autofocus>
      <p class="muted">#{gettext("We will send you a 6-digit PIN. If that e-mail does not belong to a member of the network you will receive nothing, and this page will not tell you.")}</p>
      <button type="submit">#{gettext("Send me the PIN")}</button>
    </form>
    """)
  end

  @doc "Step 2: the PIN. The same page whether or not a mail was sent."
  def pin(%{} = req, signed, request_id, csrf, error \\ nil) do
    layout(gettext("Type your PIN"), """
    #{header(req)}
    #{error_box(error)}
    <p>#{gettext("If that e-mail belongs to a member of <strong>%{network}</strong>, it already has a 6-digit PIN. It lasts 10 minutes and can be used once.", network: h(req.network))}</p>
    <form method="post" action="/oauth/authorize/pin">
      #{hidden(csrf, signed)}
      <input type="hidden" name="request_id" value="#{h(request_id)}">
      <label for="pin">PIN</label>
      <input id="pin" name="pin" inputmode="numeric" autocomplete="one-time-code" pattern="[0-9]{6}" maxlength="6" required autofocus>
      <button type="submit">#{gettext("Continue")}</button>
    </form>
    <p class="muted"><a href="/oauth/authorize?#{h(back_query(req))}">#{gettext("Start again with another e-mail")}</a></p>
    """)
  end

  @doc "Step 3: consent. `admin` and `full` (AK1) are only offered when asked, and never ticked for the person."
  def consent(%{} = req, grant, csrf) do
    boxes = Enum.map_join(req.scopes, "\n", &scope_box/1)

    layout(gettext("Do you let it connect?"), """
    #{header(req)}
    <p>#{gettext("You are in as <strong>%{email}</strong>. If you say yes, this agent will act in <strong>%{network}</strong> <strong>as you</strong>, with these permissions (you can remove the ones you do not want):", email: h(req.email), network: h(req.network))}</p>
    <form method="post" action="/oauth/authorize/consent">
      <input type="hidden" name="_csrf_token" value="#{h(csrf)}">
      <input type="hidden" name="grant" value="#{h(grant)}">
      <fieldset>
        <legend>#{gettext("Permissions")}</legend>
        #{boxes}
      </fieldset>
      <p class="muted">#{gettext("It will never have more than you have in the network. You can revoke this agent whenever you want, without affecting the others.")}</p>
      <div class="row">
        <button type="submit" name="decision" value="approve">#{gettext("Allow")}</button>
        <button type="submit" name="decision" value="deny" class="secondary">#{gettext("Do not allow")}</button>
      </div>
    </form>
    """)
  end

  @doc "A page for what cannot be redirected: an unknown client, an address that is not theirs."
  def error(message) do
    layout(gettext("Cannot continue"), "<p>#{h(message)}</p>")
  end

  defp header(req) do
    """
    <p class="agent">#{gettext("An agent that <strong>says it is “%{client}”</strong> wants to connect to the network <strong>%{network}</strong>.", client: h(req.client_name), network: h(req.network))}</p>
    <p class="muted">#{gettext("The agent wrote that name itself; nobody has checked it. If you did not ask for this connection, close this page.")}</p>
    """
  end

  defp scope_box("full") do
    ~s|<label class="check"><input type="checkbox" name="scopes[]" value="full"> #{h(scope_words("full"))} <span class="warn">#{gettext("(only if you tick it yourself)")}</span></label>|
  end

  defp scope_box("admin") do
    ~s|<label class="check"><input type="checkbox" name="scopes[]" value="admin"> #{h(scope_words("admin"))} <span class="warn">#{gettext("(only if you tick it yourself)")}</span></label>|
  end

  defp scope_box(scope) do
    ~s(<label class="check"><input type="checkbox" name="scopes[]" value="#{h(scope)}" checked> #{h(scope_words(scope))}</label>)
  end

  @doc "What a scope allows, in the active language; a scope that is not known is shown as it is."
  def scope_words("read"), do: gettext("Read what the network knows")

  def scope_words("full"),
    do: gettext("Everything you can do in this network, now and when your roles change")

  def scope_words("write"),
    do: gettext("Propose, link, dispute, ingest documents and report gaps")

  def scope_words("decide"), do: gettext("Approve, reject and archive (decide for you)")
  def scope_words("admin"), do: gettext("Administer the network (areas and members)")
  def scope_words(other), do: other

  defp hidden(csrf, signed) do
    ~s(<input type="hidden" name="_csrf_token" value="#{h(csrf)}"><input type="hidden" name="req" value="#{h(signed)}">)
  end

  defp error_box(nil), do: ""
  defp error_box(message), do: ~s(<p class="error" role="alert">#{h(message)}</p>)

  defp back_query(req) do
    URI.encode_query(
      %{
        "client_id" => req.client_id,
        "redirect_uri" => req.redirect_uri,
        "response_type" => "code",
        "code_challenge" => req.code_challenge,
        "code_challenge_method" => "S256",
        "scope" => Enum.join(req.scopes, " "),
        "resource" => TejenteWeb.OAuth.Pilot.resource(req.network),
        "state" => req.state
      }
      |> Enum.reject(fn {_k, v} -> v in [nil, ""] end)
    )
  end

  defp layout(title, body) do
    """
    <!doctype html>
    <html lang="#{h(Gettext.get_locale(TejenteWeb.Gettext))}">
    <head>
      <meta charset="utf-8">
      <meta name="viewport" content="width=device-width, initial-scale=1">
      <meta name="robots" content="noindex">
      <meta name="color-scheme" content="light">
      <title>#{h(title)}</title>
      <style>
        body{margin:0;background:#f4f6f8;color:#14202b;font:16px/1.55 system-ui,sans-serif}
        main{max-width:30rem;margin:0 auto;padding:2rem 1.25rem 4rem}
        h1{font-size:1.5rem;margin:0 0 1rem}
        label{display:block;font-weight:600;margin:1rem 0 .25rem}
        input[type=email],input[inputmode=numeric]{width:100%;box-sizing:border-box;padding:.7rem .8rem;border:1px solid #6b7f91;border-radius:8px;font-size:1.1rem}
        input[inputmode=numeric]{letter-spacing:.35em;font-family:ui-monospace,monospace}
        button{margin-top:1rem;padding:.7rem 1.1rem;min-height:44px;border:0;border-radius:8px;background:#14202b;color:#fff;font-size:1rem;font-weight:600;cursor:pointer}
        button.secondary{background:#fff;color:#14202b;border:1px solid #14202b}
        .row{display:flex;gap:.75rem;flex-wrap:wrap}
        .muted{color:#54687a;font-size:.92rem}.warn{color:#9a5b00}
        .error{background:#fdecea;color:#8a1f17;padding:.7rem .9rem;border-radius:8px}
        .agent{font-size:1.05rem}
        fieldset{border:1px solid #d7e0e7;border-radius:8px;padding:.5rem .9rem 1rem;background:#fff}
        .check{font-weight:400;display:flex;gap:.6rem;align-items:center;margin:.6rem 0;min-height:44px}
        a{color:#1d5fd1}
        :focus-visible{outline:3px solid #1d5fd1;outline-offset:2px}
      </style>
    </head>
    <body><main><h1>#{h(title)}</h1>#{body}</main></body>
    </html>
    """
  end

  defp h(nil), do: ""

  defp h(value),
    do: value |> to_string() |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()
end
