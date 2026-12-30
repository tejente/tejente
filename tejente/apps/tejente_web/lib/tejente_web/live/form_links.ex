defmodule TejenteWeb.FormLinks do
  @moduledoc """
  The open links of a form on its management page (FM73, FM78): each with its use, creating one, changing
  its daily limit and revoking it.
  The events are `TejenteWeb.FormsLive`'s.
  """
  use TejenteWeb, :html

  alias TejenteWeb.{Cajetin, Format, Typed}

  attr :desk, :map, required: true
  attr :new_link, Typed, default: nil
  attr :request, :string, required: true
  attr :confirm, :any, default: nil
  attr :read_only, :boolean, required: true
  attr :bag, :string, required: true, doc: "the address of the page of this form"

  def section(assigns) do
    ~H"""
    <section id="form-links" class="cj-card" aria-labelledby="form-links-title">
      <h2 id="form-links-title" class="cj-key-header">{gettext("Open links")}</h2>
      <div class="cj-pad cj-stack">
        <p class="cj-small">
          {gettext(
            "Whoever has an open link sends this form with no account, and can fill its day. Revoke a link to stop it."
          )}
        </p>
        <div
          :if={@new_link}
          id="new-link"
          tabindex="-1"
          class="cj-notice cj-active cj-stack"
          role="group"
          aria-labelledby="new-link-title"
        >
          <p id="new-link-title">✓ {gettext("Copy the link now: it is not shown again.")}</p>
          <p id="new-link-address" class="cj-form-text"><code>{@new_link.values.address}</code></p>
          <div class="cj-actions">
            <button
              type="button"
              id="new-link-copy"
              data-copied={gettext("Copied")}
              class="cj-btn"
              phx-click={JS.dispatch("tejente:copy", to: "#new-link-address")}
            >
              {gettext("Copy the link")}
            </button>
            <button type="button" id="new-link-done" class="cj-btn cj-btn-ghost" phx-click="link_done">
              {gettext("I have copied it")}
            </button>
          </div>
        </div>
        <p :if={@desk.links == []} id="no-links">{gettext("It has no open link.")}</p>
      </div>
      <ul :if={@desk.links != []} class="cj-today-list">
        <li :for={link <- @desk.links} id={"link-#{link.id}"} class="cj-key-row cj-entry-row">
          <p class="cj-today-title cj-form-text">{link.name}</p>
          <p class="cj-small cj-form-meta">
            <.state_mark state={link.state} />
            <span data-use>
              {gettext("%{sent} of %{limit} today (UTC)",
                sent: Format.number(link.sent_today),
                limit: Format.number(link.daily_limit)
              )}
            </span>
            <span>{gettext("%{count} in all", count: Format.number(link.sent_total))}</span>
            <span>{gettext("Made %{when} UTC", when: Format.datetime(link.created_at))}</span>
            <span :if={link[:ends_at]}>
              {gettext("Ends %{when} UTC", when: Format.datetime(link.ends_at))}
            </span>
            <span :if={link[:last_sent_at]}>
              {gettext("Last used %{when} UTC", when: Format.datetime(link.last_sent_at))}
            </span>
          </p>
          <form
            :if={link.state == :active and not @read_only}
            id={"link-limit-#{link.id}"}
            class="cj-actions cj-link-limit"
            phx-submit="link_update"
          >
            <input type="hidden" name="link" value={link.id} />
            <input type="hidden" name="request" value={@request} />
            <div class="cj-field">
              <label for={"link-limit-input-#{link.id}"}>{gettext("Submissions a day")}</label>
              <input
                id={"link-limit-input-#{link.id}"}
                name="limit"
                type="number"
                min="1"
                max="1000"
                value={link.daily_limit}
                required
              />
            </div>
            <button type="submit" class="cj-btn cj-btn-ghost" phx-disable-with={gettext("Saving…")}>
              {gettext("Change the limit")}
            </button>
          </form>
          <div class="cj-actions">
            <.link class="cj-btn cj-btn-ghost" patch={@bag <> "&link=" <> link.id}>
              {gettext("What it sent")}
            </.link>
            <button
              :if={link.state == :active and not @read_only}
              type="button"
              id={"link_revoke-#{link.id}"}
              class="cj-btn cj-btn-quiet cj-btn-danger"
              phx-click="ask"
              phx-value-act="link_revoke"
              phx-value-id={link.id}
            >
              {gettext("Revoke")}
            </button>
          </div>
          <div
            :if={@confirm == {"link_revoke", link.id}}
            id="confirm"
            class="cj-notice cj-warn cj-stack"
            role="group"
            aria-labelledby="confirm-text"
          >
            <p id="confirm-text">
              {gettext("Revoke this link? It cannot be opened again: make a new one if needed.")}
            </p>
            <div class="cj-actions">
              <button
                type="button"
                id="confirm-cancel"
                class="cj-btn cj-btn-ghost"
                phx-click="cancel"
                phx-mounted={JS.focus()}
              >
                {gettext("Cancel")}
              </button>
              <button
                type="button"
                id="confirm-ok"
                class="cj-btn cj-btn-danger"
                phx-click="link_revoke"
                phx-value-id={link.id}
              >
                {gettext("Revoke it")}
              </button>
            </div>
          </div>
        </li>
      </ul>
      <form
        :if={@desk.state == :published and not @read_only}
        id="link-new"
        class="cj-pad cj-stack"
        phx-submit="link_create"
      >
        <h3 class="cj-label">{gettext("New open link")}</h3>
        <input type="hidden" name="request" value={@request} />
        <div class="cj-field">
          <label for="link-name">{gettext("Name, to tell it apart")}</label>
          <input id="link-name" name="link[name]" type="text" maxlength="100" required />
        </div>
        <div class="cj-field">
          <label for="link-ends">{gettext("Last day, in UTC (optional)")}</label>
          <input id="link-ends" name="link[ends]" type="date" />
        </div>
        <div class="cj-field">
          <label for="link-limit">{gettext("Submissions a day, from 1 to 1,000")}</label>
          <input id="link-limit" name="link[limit]" type="number" min="1" max="1000" value="100" />
        </div>
        <div class="cj-actions">
          <Cajetin.button id="link-create" type="submit" phx-disable-with={gettext("Creating…")}>
            {gettext("Create the link")}
          </Cajetin.button>
        </div>
      </form>
    </section>
    """
  end

  attr :state, :atom, required: true

  defp state_mark(assigns) do
    {symbol, word, kind} = state(assigns.state)
    assigns = assign(assigns, symbol: symbol, word: word, kind: kind)

    ~H"""
    <span class={["cj-mark px-2 py-0.5 text-xs", @kind]} data-state={@state}>{@symbol} {@word}</span>
    """
  end

  defp state(:active), do: {"✓", pgettext("link state", "open"), "cj-active"}
  defp state(:revoked), do: {"–", pgettext("link state", "revoked"), "cj-expired"}
  defp state(:ended), do: {"–", pgettext("link state", "ended"), "cj-expired"}
end
