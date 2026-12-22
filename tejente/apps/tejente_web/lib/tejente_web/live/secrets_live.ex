defmodule TejenteWeb.SecretsLive do
  @moduledoc """
  Secrets (OS13, OS19, OS20, ADR-103): send a text that can be read once, see the ones sent and cancel them,
  and read the audit of the exchange.

  The text is typed in a field with no `name` and outside any form: no form post, `phx-change` or form
  recovery can carry it, with or without the script. The `SecretSend` hook encrypts it in the browser and
  pushes only the ciphertext; the server answers with the link token, and the browser puts the link together
  with the key, which it never sends.
  """
  use TejenteWeb, :live_view

  alias Tejente.Knowledge.Secrets.Application.{AuditLog, Cancel, Create, ListSecrets}
  alias Tejente.Shared.Actor
  alias TejenteWeb.{Cajetin, Format, Mail, Net}

  # the page of the audit, as the other lists
  @page 20

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(page_title: gettext("Secrets"), mail?: Mail.enabled?(), audit: [])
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
      owner_user_id: Actor.principal_id(socket.assigns.current_actor)
    }

    case Create.run(socket.assigns.deps, socket.assigns.member.id, cmd) do
      {:ok, %{token: token}} ->
        {:reply, %{ok: true, token: token}, load(socket)}

      {:error, error} ->
        {:reply, %{ok: false, message: message(error)}, socket}
    end
  end

  def handle_event("cancel", %{"id" => id}, socket) do
    case Cancel.run(socket.assigns.deps, socket.assigns.member.id, %{secret_id: id}) do
      {:ok, _} -> {:noreply, load(socket)}
      {:error, error} -> {:noreply, socket |> put_flash(:error, Net.message(error)) |> load()}
    end
  end

  def handle_event("more", _params, socket),
    do: {:noreply, load(socket, length(socket.assigns.audit) + @page)}

  @impl true
  def handle_info({:network_changed, _network}, socket), do: {:noreply, load(socket)}
  def handle_info(_message, socket), do: {:noreply, socket}

  # The audit is read again from the first page up to the number shown, so what changed meanwhile is never
  # repeated or lost.
  defp load(socket, want \\ nil) do
    %{deps: deps, member: %{id: me}, audit: shown} = socket.assigns
    {:ok, secrets} = ListSecrets.run(deps, me)
    page = audit_pages(deps, me, want || max(length(shown), @page))

    assign(socket,
      secrets: secrets,
      audit: page.entries,
      audit_total: page.total,
      audit_cursor: page.next_cursor
    )
  end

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

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.net flash={@flash} active={:explore} {net_assigns(assigns)}>
      <Cajetin.page_header
        title={gettext("Secrets")}
        intro={
          gettext(
            "Send a password or a key that can be read once. Your browser encrypts it: the server cannot read it."
          )
        }
      />

      <Cajetin.notice :if={!@mail?}>
        ! {gettext(
          "This installation does not send e-mail: there is no PIN, and whoever has the link can read the secret."
        )}
      </Cajetin.notice>

      <section :if={!@read_only} class="cj-card cj-pad">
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
              {who(entry.actor)} ({channel(entry.channel)}) · {gettext("sent by %{name}",
                name: entry.owner
              )}
              <span :if={entry.recipient_email}>
                · {gettext("to %{email}", email: entry.recipient_email)}
              </span>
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
