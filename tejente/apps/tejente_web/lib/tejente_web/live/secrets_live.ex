defmodule TejenteWeb.SecretsLive do
  @moduledoc """
  Secrets (OS13, OS19, OS20, ADR-103; OS21, OS26, ADR-104): send a text that can be read once, ask somebody
  for one, see both and cancel them, and read the audit of the exchange.

  The text is typed in a field with no `name` and outside any form: no form post, `phx-change` or form
  recovery can carry it, with or without the script. The `SecretSend` hook encrypts it in the browser and
  pushes only the ciphertext; the server answers with the link token, and the browser puts the link together
  with the key, which it never sends.

  A requested secret is read only here, by the requester, in a signed-in session: the text travels in the answer
  to one event (the `SecretReveal` hook) and is in no assign, and the paste link in the answer to another, shown
  once.
  """
  use TejenteWeb, :live_view

  alias Tejente.Knowledge.Secrets.Application.{
    AuditLog,
    Cancel,
    Create,
    ListRequests,
    ListSecrets,
    RequestSecret,
    RevealRequest
  }

  alias Tejente.Shared.Actor
  alias TejenteWeb.{Cajetin, Format, Mail, Net, SignedLinks}

  # the page of the audit, as the other lists
  @page 20

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(
       page_title: gettext("Secrets"),
       mail?: Mail.enabled_for?(socket.assigns.network),
       audit: []
     )
     |> load()}
  end

  @impl true
  def handle_event("create", params, socket) do
    cmd = %{
      subject: params["subject"],
      ciphertext: decode(params["ciphertext"]),
      iv: decode(params["iv"]),
      ttl_seconds: seconds(params["ttl"]),
      recipient_email: params["email"],
      mail?: socket.assigns.mail?,
      owner_user_id: user_id(socket)
    }

    case Create.run(socket.assigns.deps, socket.assigns.member.id, cmd) do
      {:ok, %{token: token}} ->
        {:reply, %{ok: true, token: token}, load(socket)}

      {:error, error} ->
        {:reply, %{ok: false, message: message(error)}, socket}
    end
  end

  def handle_event("request", params, socket) do
    cmd = %{
      subject: params["subject"],
      ttl_seconds: seconds(params["ttl"]),
      recipient_email: params["email"],
      mail?: socket.assigns.mail?,
      owner_user_id: user_id(socket)
    }

    case RequestSecret.run(socket.assigns.deps, socket.assigns.member.id, cmd) do
      {:ok, %{token: token}} ->
        link = "#{SignedLinks.base()}/s/paste##{socket.assigns.network}.#{token}"
        {:reply, %{ok: true, link: link}, load(socket)}

      {:error, error} ->
        {:reply, %{ok: false, message: request_message(error)}, socket}
    end
  end

  def handle_event("reveal", %{"id" => id}, socket) do
    cmd = %{secret_id: id, owner_user_id: user_id(socket)}

    case RevealRequest.run(socket.assigns.deps, socket.assigns.member.id, cmd) do
      {:ok, %{content: content, subject: subject}} ->
        # what is stored is gone: the text is answered now, whatever reading the screen again does
        send(self(), :reload)
        title = gettext("The secret of “%{subject}”", subject: subject)
        {:reply, %{ok: true, title: title, content: content}, socket}

      {:error, error} ->
        {:reply, %{ok: false, message: request_message(error)}, load(socket)}
    end
  end

  def handle_event("cancel", %{"id" => id}, socket) do
    cmd = %{secret_id: id, owner_user_id: user_id(socket)}

    case Cancel.run(socket.assigns.deps, socket.assigns.member.id, cmd) do
      {:ok, _} -> {:noreply, load(socket)}
      {:error, error} -> {:noreply, socket |> put_flash(:error, Net.message(error)) |> load()}
    end
  end

  def handle_event("more", _params, socket),
    do: {:noreply, load(socket, length(socket.assigns.audit) + @page)}

  @impl true
  def handle_info({:network_changed, _network}, socket), do: {:noreply, load(socket)}
  def handle_info(:reload, socket), do: {:noreply, load(socket)}
  def handle_info(_message, socket), do: {:noreply, socket}

  # The audit is read again from the first page up to the number shown, so what changed meanwhile is never
  # repeated or lost.
  defp load(socket, want \\ nil) do
    %{deps: deps, member: %{id: me}, audit: shown} = socket.assigns
    {:ok, secrets} = ListSecrets.run(deps, me)
    {:ok, requests} = ListRequests.run(deps, me, %{owner_user_id: user_id(socket)})
    page = audit_pages(deps, me, want || max(length(shown), @page))

    assign(socket,
      secrets: secrets,
      requests: requests,
      audit: page.entries,
      audit_total: page.total,
      audit_cursor: page.next_cursor
    )
  end

  defp user_id(socket), do: Actor.principal_id(socket.assigns.current_actor)

  defp audit_pages(deps, me, want, cursor \\ nil, shown \\ []) do
    {:ok, page} = AuditLog.run(deps, me, %{limit: @page, cursor: cursor})
    entries = shown ++ page.entries

    if page.next_cursor && length(entries) < want,
      do: audit_pages(deps, me, want, page.next_cursor, entries),
      else: %{page | entries: entries}
  end

  defp decode(value) when is_binary(value) do
    case Base.url_decode64(value, padding: false) do
      {:ok, bytes} -> bytes
      :error -> nil
    end
  end

  defp decode(_value), do: nil

  # "" and anything that is not a number are refused by the use case, not turned into the default
  defp seconds(nil), do: nil

  defp seconds(value) when is_binary(value) do
    case Integer.parse(value) do
      {n, ""} -> n
      _ -> value
    end
  end

  defp seconds(value), do: value

  defp message(%{code: :invalid_input}),
    do:
      gettext(
        "Check the form: a subject, a text of at most 10 KB and, when asked, a valid e-mail."
      )

  defp message(error), do: Net.message(error)

  defp request_message(%{code: :invalid_input}),
    do: gettext("Check the form: a subject and, when asked, a valid e-mail.")

  defp request_message(%{code: :secrets_unavailable}),
    do: gettext("This server has no vault key: it cannot keep a requested secret.")

  defp request_message(%{code: :invalid_transition}),
    do: gettext("There is nothing to read: it was read, cancelled or has expired.")

  defp request_message(error), do: Net.message(error)

  defp ttls do
    [
      {3600, gettext("1 hour")},
      {86_400, gettext("24 hours")},
      {3 * 86_400, gettext("3 days")},
      {7 * 86_400, gettext("7 days")}
    ]
  end

  defp state_word(:pending), do: {"○", pgettext("secret", "Pending"), "cj-todo"}
  defp state_word(:collected), do: {"✓", pgettext("secret", "Collected"), "cj-active"}
  defp state_word(:cancelled), do: {"–", pgettext("secret", "Cancelled"), "cj-expired"}
  defp state_word(:expired), do: {"–", pgettext("secret", "Expired"), "cj-expired"}

  defp request_word(:waiting), do: {"○", pgettext("secret request", "Waiting"), "cj-todo"}
  defp request_word(:pasted), do: {"●", pgettext("secret request", "Pasted"), "cj-active"}
  defp request_word(:revealed), do: {"✓", pgettext("secret request", "Read"), "cj-expired"}
  defp request_word(state), do: state_word(state)

  defp action_word(:requested), do: pgettext("secret audit", "Asked for")
  defp action_word(:pasted), do: pgettext("secret audit", "Pasted")
  defp action_word(:created), do: pgettext("secret audit", "Created")
  defp action_word(:opened), do: pgettext("secret audit", "Link opened")
  defp action_word(:pin_failed), do: pgettext("secret audit", "Wrong PIN")
  defp action_word(:collected), do: pgettext("secret audit", "Collected")
  defp action_word(:cancelled), do: pgettext("secret audit", "Cancelled")
  defp action_word(:expired), do: pgettext("secret audit", "Expired")

  defp who(nil), do: gettext("Whoever had the link")
  defp who("system:scheduler"), do: gettext("The system")
  defp who(actor), do: actor

  defp channel("agent"), do: pgettext("secret audit", "by an agent")
  defp channel(_web), do: pgettext("secret audit", "by web")

  defp by(%{kind: :request, owner: name}), do: gettext("asked by %{name}", name: name)
  defp by(%{owner: name}), do: gettext("sent by %{name}", name: name)

  defp other_side(%{recipient_email: nil}), do: nil

  defp other_side(%{kind: :request, recipient_email: email}),
    do: gettext("asked of %{email}", email: email)

  defp other_side(%{recipient_email: email}), do: gettext("to %{email}", email: email)

  defp depositor(%{depositor_verified: true, depositor_email: email}),
    do: gettext("pasted by %{email}, verified with a PIN", email: email)

  defp depositor(%{depositor_verified: false, depositor_email: nil}),
    do: gettext("who pasted it is not verified")

  defp depositor(%{depositor_verified: false, depositor_email: email}),
    do: gettext("asked of %{email}, who pasted it is not verified", email: email)

  defp depositor(_entry), do: nil

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.net flash={@flash} active={:secrets} {net_assigns(assigns)}>
      <Cajetin.page_header
        title={gettext("Secrets")}
        intro={gettext("Send a password or a key that can be read once, or ask somebody for one.")}
      />

      <Cajetin.notice :if={!@mail?}>
        ! {gettext(
          "This installation does not send e-mail: there is no PIN, and whoever has the link can read the secret."
        )}
      </Cajetin.notice>

      <section :if={!@read_only} class="cj-card cj-pad cj-stack">
        <h2 class="font-bold">{gettext("Send a secret")}</h2>
        <p>{gettext("Your browser encrypts what you send: the server cannot read it.")}</p>
        <div
          id="secret-send"
          class="cj-stack"
          phx-hook="SecretSend"
          phx-update="ignore"
          data-network={@network}
          data-empty={gettext("Write the secret and a subject.")}
          data-too-big={gettext("The secret takes at most 10 KB.")}
          data-no-crypto={
            gettext(
              "This browser cannot encrypt here: use https and an up-to-date browser. Nothing has been sent."
            )
          }
          data-copied={gettext("Copied")}
          data-failed={
            gettext(
              "The link could not be created. What you typed is still here: check the list below and try again."
            )
          }
        >
          <div class="cj-field">
            <label for="secret-text">{gettext("Secret")}</label>
            <textarea
              id="secret-text"
              rows="5"
              autocomplete="off"
              autocorrect="off"
              autocapitalize="off"
              spellcheck="false"
              data-gramm="false"
            ></textarea>
          </div>
          <div class="cj-field">
            <label for="secret-subject">{gettext("Subject (whoever receives it reads it)")}</label>
            <input id="secret-subject" maxlength="200" autocomplete="off" />
          </div>
          <div class="cj-field">
            <label for="secret-ttl">{gettext("It can be read for")}</label>
            <select id="secret-ttl">
              <option
                :for={{seconds, label} <- ttls()}
                value={seconds}
                selected={seconds == 86_400}
              >
                {label}
              </option>
            </select>
          </div>
          <div :if={@mail?} class="cj-field">
            <label for="secret-email">{gettext("E-mail of who will read it")}</label>
            <input id="secret-email" type="email" autocomplete="off" />
          </div>
          <noscript>
            <p class="cj-notice cj-warn">
              {gettext("This screen needs JavaScript: the secret is encrypted in your browser.")}
            </p>
          </noscript>
          <p class="cj-notice cj-error" data-role="error" role="alert" hidden></p>
          <div class="cj-actions">
            <button id="secret-create" type="button" class="cj-btn" disabled>
              {gettext("Create the link")}
            </button>
          </div>
          <div class="cj-stack" data-role="result" hidden>
            <p class="cj-notice cj-active">
              {gettext("Copy the link now and send it yourself: it is not shown again.")}
            </p>
            <pre id="secret-link" class="cj-code cj-secret"></pre>
            <div class="cj-actions">
              <button type="button" class="cj-btn" data-action="copy">{gettext("Copy the link")}</button>
            </div>
          </div>
        </div>
      </section>

      <section :if={!@read_only} class="cj-card cj-pad cj-stack">
        <h2 class="font-bold">{gettext("Ask somebody for a secret")}</h2>
        <p>
          {gettext(
            "You get a link to give them: they paste the secret and only you read it, once, here. The server encrypts it to keep it, so this server can read it."
          )}
        </p>
        <p :if={!@mail?} class="cj-notice cj-warn">
          ! {gettext(
            "Without e-mail there is no PIN: whoever has the link can paste, and who does is not verified."
          )}
        </p>
        <div
          id="secret-request"
          class="cj-stack"
          phx-hook="SecretRequest"
          phx-update="ignore"
          data-empty={gettext("Write a subject.")}
          data-copied={gettext("Copied")}
          data-failed={gettext("The link could not be created. Check the list below and try again.")}
        >
          <div class="cj-field">
            <label for="request-subject">
              {gettext("What you ask for (whoever opens the link reads it)")}
            </label>
            <input id="request-subject" maxlength="200" autocomplete="off" />
          </div>
          <div class="cj-field">
            <label for="request-email">
              {if @mail?,
                do: gettext("E-mail of who will paste it"),
                else: gettext("E-mail of who will paste it (optional)")}
            </label>
            <input id="request-email" type="email" autocomplete="off" />
          </div>
          <div class="cj-field">
            <label for="request-ttl">{gettext("It can be pasted and read for")}</label>
            <select id="request-ttl">
              <option
                :for={{seconds, label} <- ttls()}
                value={seconds}
                selected={seconds == 86_400}
              >
                {label}
              </option>
            </select>
          </div>
          <p class="cj-notice cj-error" data-role="error" role="alert" hidden></p>
          <div class="cj-actions">
            <button id="request-create" type="button" class="cj-btn" disabled>
              {gettext("Create the paste link")}
            </button>
          </div>
          <div class="cj-stack" data-role="result" hidden>
            <p class="cj-notice cj-active">
              {gettext("Copy the link now and give it to them yourself: it is not shown again.")}
            </p>
            <pre id="request-link" class="cj-code cj-secret"></pre>
            <div class="cj-actions">
              <button type="button" class="cj-btn" data-action="copy">{gettext("Copy the link")}</button>
            </div>
          </div>
        </div>
      </section>

      <section id="secret-requests" class="cj-card">
        <h2 class="cj-key-header">{gettext("Secrets you have asked for")}</h2>
        <p :if={@requests == []} class="cj-pad cj-muted">{gettext("You have asked for none yet.")}</p>
        <div :for={request <- @requests} class="cj-key-row">
          <div>
            <strong class="cj-wrap">{request.subject}</strong>
            <div class="cj-key-meta">
              {gettext("Asked %{date}", date: Format.datetime(request.created_at))} · {gettext(
                "until %{date}",
                date: Format.datetime(request.expires_at)
              )}
              <span :if={request.recipient_email} class="cj-wrap">
                · {request.recipient_email}
              </span>
              <span :if={request.channel == "agent"}>· {pgettext("secret audit", "by an agent")}</span>
            </div>
          </div>
          <div class="cj-key-side">
            <% {symbol, word, kind} = request_word(request.state) %>
            <span class={["cj-mark px-2 py-0.5 text-xs", kind]}>{symbol} {word}</span>
            <button
              :if={request.state == :pasted and !@read_only}
              type="button"
              class="cj-btn"
              data-reveal={request.id}
            >
              {gettext("Read it")}
            </button>
            <Cajetin.button
              :if={request.state in [:waiting, :pasted] and !@read_only}
              type="button"
              quiet
              phx-click="cancel"
              phx-value-id={request.id}
              data-confirm={gettext("Cancel it? The link stops working for good.")}
            >
              {gettext("Cancel")}
            </Cajetin.button>
          </div>
        </div>
        <div
          id="secret-reveal"
          phx-hook="SecretReveal"
          phx-update="ignore"
          data-confirm={gettext("It is shown only once and then deleted. Show it now?")}
          data-copied={gettext("Copied")}
          data-failed={gettext("The server could not be reached. Try again.")}
        >
          <p class="cj-notice cj-error mx-6 my-4" data-role="error" role="alert" hidden></p>
          <div
            class="cj-pad cj-stack border-t border-[var(--cj-ink)]"
            data-role="revealed"
            hidden
          >
            <div class="cj-label cj-wrap" data-role="title"></div>
            <pre id="requested-content" class="cj-code cj-secret"></pre>
            <div class="cj-actions">
              <button type="button" class="cj-btn" data-action="copy">{gettext("Copy")}</button>
            </div>
            <p class="cj-small">{gettext("Keep it now: it is not shown again.")}</p>
          </div>
        </div>
      </section>

      <section id="secrets" class="cj-card">
        <h2 class="cj-key-header">{gettext("Secrets you have sent")}</h2>
        <p :if={@secrets == []} class="cj-pad cj-muted">{gettext("You have sent none yet.")}</p>
        <div :for={secret <- @secrets} class="cj-key-row">
          <div>
            <strong class="cj-wrap">{secret.subject}</strong>
            <div class="cj-key-meta">
              {gettext("Sent %{date}", date: Format.datetime(secret.created_at))} · {gettext(
                "until %{date}",
                date: Format.datetime(secret.expires_at)
              )}
              <span :if={secret.recipient_email} class="cj-wrap">
                · {secret.recipient_email}
              </span>
            </div>
          </div>
          <div class="cj-key-side">
            <% {symbol, word, kind} = state_word(secret.state) %>
            <span class={["cj-mark px-2 py-0.5 text-xs", kind]}>{symbol} {word}</span>
            <Cajetin.button
              :if={secret.state == :pending and !@read_only}
              type="button"
              quiet
              phx-click="cancel"
              phx-value-id={secret.id}
              data-confirm={gettext("Cancel it? The link stops working for good.")}
            >
              {gettext("Cancel")}
            </Cajetin.button>
          </div>
        </div>
      </section>

      <section id="secret-audit" class="cj-card">
        <h2 class="cj-key-header">{gettext("Audit")}</h2>
        <p :if={@audit == []} class="cj-pad cj-muted">{gettext("Nothing yet.")}</p>
        <div :for={entry <- @audit} class="cj-key-row">
          <div>
            <strong>{action_word(entry.action)}</strong>
            <span class="cj-wrap">· {entry.subject}</span>
            <div class="cj-key-meta cj-wrap">
              {who(entry.actor)} ({channel(entry.channel)}) · {by(entry)}
              <span :if={entry.action != :pasted && other_side(entry)}>
                · {other_side(entry)}
              </span>
              <span :if={depositor(entry)}>· {depositor(entry)}</span>
            </div>
          </div>
          <div class="cj-key-meta">{Format.datetime(entry.at)}</div>
        </div>
      </section>
      <Cajetin.more_button
        :if={@audit != []}
        id="secret-audit-more"
        shown={length(@audit)}
        total={@audit_total}
        more={@audit_cursor != nil}
      />
    </Layouts.net>
    """
  end
end
