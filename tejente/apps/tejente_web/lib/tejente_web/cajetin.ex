defmodule TejenteWeb.Cajetin do
  @moduledoc """
  The components of the web (design `README.md`, "cajetín"): the claim block, the state marks, the
  ruled strip and the form pieces. Every state has a symbol and a word, never colour alone; a claim is
  never shown without its strip. Copy goes through Gettext (I18N3).
  """
  use Phoenix.Component
  use Gettext, backend: TejenteWeb.Gettext

  alias TejenteWeb.Format

  @doc "State of a claim or proposal: symbol, word and colour."
  attr :state, :atom, required: true
  attr :class, :string, default: nil

  def state_mark(assigns) do
    {symbol, word, kind} = mark(assigns.state)
    assigns = assign(assigns, symbol: symbol, word: word, kind: kind)

    ~H"""
    <span class={["cj-mark px-2 py-0.5 text-xs", @kind, @class]} data-state={@state}>{@symbol} {@word}</span>
    """
  end

  @doc "The colour class of a state, for a band or cell that holds its mark."
  def state_class(state), do: elem(mark(state), 2)

  defp mark(:active), do: {"✓", pgettext("claim state", "active"), "cj-active"}
  defp mark(:suspect), do: {"!", pgettext("claim state", "suspect"), "cj-warn"}
  defp mark(:disputed), do: {"!", pgettext("claim state", "in dispute"), "cj-warn"}
  defp mark(:proposed), do: {"○", pgettext("claim state", "proposed"), "cj-todo"}
  defp mark(:new), do: {"○", pgettext("claim state", "new"), "cj-todo"}
  defp mark(:change), do: {"○", pgettext("claim state", "change"), "cj-todo"}
  defp mark(:expired), do: {"–", pgettext("claim state", "expired"), "cj-expired"}
  defp mark(:historical), do: {"–", pgettext("claim state", "historical"), "cj-expired"}
  defp mark(:archived), do: {"–", pgettext("claim state", "archived"), "cj-expired"}
  defp mark(:deleted), do: {"–", pgettext("claim state", "deleted"), "cj-expired"}
  defp mark(:move), do: {"○", pgettext("claim state", "area change"), "cj-todo"}
  defp mark(:unanswered), do: {"?", pgettext("claim state", "unanswered"), "cj-expired"}
  defp mark(:predicted), do: {"?", pgettext("claim state", "predicted"), "cj-expired"}
  defp mark(:expiring), do: {"–", pgettext("claim state", "expiring"), "cj-expired"}
  defp mark(:suspended), do: {"!", pgettext("claim state", "suspended · read only"), "cj-warn"}
  defp mark(:error), do: {"!", pgettext("claim state", "error"), "cj-error"}
  defp mark(other), do: {"○", to_string(other), "cj-todo"}

  @doc "A count as the language writes it: `1,320` in English, `1.320` in Spanish."
  @spec number(non_neg_integer()) :: String.t()
  def number(n), do: Format.number(n)

  @doc "A cell of the ruled strip: a small label over a value (or the inner block)."
  attr :label, :string, required: true
  attr :grow, :integer, default: 1
  slot :inner_block, required: true

  def strip_cell(assigns) do
    ~H"""
    <div class="cj-cell" style={"flex-grow: #{@grow}"}>
      <div class="cj-label">{@label}</div>
      <div class="font-bold">{render_slot(@inner_block)}</div>
    </div>
    """
  end

  @doc """
  The signature of the product: the statement, then the ruled strip with state, owner, source and expiry.
  `claim` is a map with `text`, `state`, `owner`, `source`, `valid_until`; `reason` explains a suspect state.
  """
  attr :claim, :map, required: true
  attr :href, :string, default: nil
  attr :reason, :string, default: nil

  attr :heading, :boolean,
    default: false,
    doc: "the statement is the h1 of the page (the claim page)"

  slot :banner, doc: "between the strip and the actions: what is waiting about this claim"
  slot :actions

  def claim_block(assigns) do
    ~H"""
    <article class="cj-card" data-claim={@claim.id}>
      <h1 :if={@heading} class="cj-statement">{@claim.text}</h1>
      <p :if={!@heading} class="cj-statement">{@claim.text}</p>
      <div class="cj-strip">
        <div class={["cj-cell", state_class(@claim.state)]}>
          <div class="cj-label">{gettext("State")}</div>
          <div class="font-bold">
            <.state_mark state={@claim.state} class="!p-0 !bg-transparent" />
          </div>
        </div>
        <.strip_cell :if={@reason} label={gettext("Reason")} grow={3}>{@reason}</.strip_cell>
        <.strip_cell label={gettext("Owner")} grow={2}>{@claim.owner}</.strip_cell>
        <.strip_cell label={gettext("Source")} grow={3}>
          <a :if={@href} href={@href}>{@claim.source}</a>
          <span :if={!@href}>{@claim.source}</span>
        </.strip_cell>
        <.strip_cell label={gettext("Expires")} grow={2}>{@claim.valid_until || "—"}</.strip_cell>
      </div>
      {render_slot(@banner)}
      <div :if={@actions != []} class="cj-strip">
        <div class="cj-cell flex flex-wrap items-center gap-4">{render_slot(@actions)}</div>
      </div>
    </article>
    """
  end

  @doc "The profile of an API key: symbol, word and colour (ADR-034)."
  attr :profile, :atom, required: true

  def profile_mark(assigns) do
    {symbol, word, kind} = profile_mark_data(assigns.profile)
    assigns = assign(assigns, symbol: symbol, word: word, kind: kind)

    ~H"""
    <span class={["cj-mark", @kind]} data-profile={@profile}>{@symbol} {@word}</span>
    """
  end

  defp profile_mark_data(:read), do: {"○", pgettext("key profile", "read"), "cj-todo"}
  defp profile_mark_data(:full), do: {"!", pgettext("key profile", "full"), "cj-warn"}
  defp profile_mark_data(:custom), do: {"·", pgettext("key profile", "custom"), "cj-expired"}

  @doc "A button; `quiet` is the underlined text style, `danger` the destructive one."
  attr :quiet, :boolean, default: false
  attr :danger, :boolean, default: false
  attr :class, :string, default: nil
  attr :rest, :global, include: ~w(href navigate patch method disabled type name value form)
  slot :inner_block, required: true

  def button(%{rest: %{href: _}} = assigns), do: link_button(assigns)
  def button(%{rest: %{navigate: _}} = assigns), do: link_button(assigns)
  def button(%{rest: %{patch: _}} = assigns), do: link_button(assigns)

  def button(assigns) do
    ~H"""
    <button class={classes(@quiet, @danger, @class)} {@rest}>{render_slot(@inner_block)}</button>
    """
  end

  defp link_button(assigns) do
    ~H"""
    <.link class={classes(@quiet, @danger, @class)} {@rest}>{render_slot(@inner_block)}</.link>
    """
  end

  defp classes(quiet, danger, extra),
    do: ["cj-btn", quiet && "cj-btn-quiet", danger && "cj-btn-danger", extra]

  @doc "A labelled input."
  attr :id, :string, required: true
  attr :label, :string, required: true
  attr :name, :string, required: true
  attr :type, :string, default: "text"
  attr :value, :any, default: nil
  attr :error, :string, default: nil

  attr :describedby, :string,
    default: nil,
    doc: "the id of a hint the field has besides its error"

  attr :rest, :global,
    include:
      ~w(autocomplete placeholder required readonly rows maxlength minlength min max step inputmode list)

  def field(assigns) do
    ~H"""
    <div class="cj-field">
      <label for={@id}>{@label}</label>
      <textarea
        :if={@type == "textarea"}
        id={@id}
        name={@name}
        aria-invalid={@error && "true"}
        aria-describedby={described(@error && @id <> "-error", @describedby)}
        {@rest}
      >{@value}</textarea>
      <input
        :if={@type != "textarea"}
        id={@id}
        name={@name}
        type={@type}
        value={@value}
        aria-invalid={@error && "true"}
        aria-describedby={described(@error && @id <> "-error", @describedby)}
        {@rest}
      />
      <div :if={@error} id={@id <> "-error"} class="cj-notice cj-error" role="alert">
        ! {@error}
      </div>
    </div>
    """
  end

  defp described(error_id, hint_id) do
    case Enum.filter([error_id, hint_id], &is_binary/1) do
      [] -> nil
      ids -> Enum.join(ids, " ")
    end
  end

  @doc """
  One translated sentence with a link, a `<code>` or any markup inside it. The sentence is a single msgid
  with `%{name}` marks, so a language can put the link wherever its grammar wants; each mark is filled
  with the `:part` of that name. Call it with the mark as its own value so `gettext` leaves it alone:

      <.sentence text={gettext("Try fewer words or %{link}.", link: "%{link}")}>
        <:part name="link"><.link navigate={...}>{gettext("ask in Explore")}</.link></:part>
      </.sentence>
  """
  attr :text, :string, required: true

  slot :part, required: true do
    attr :name, :string, required: true
  end

  def sentence(assigns) do
    pieces =
      ~r/%\{(\w+)\}/
      |> Regex.split(assigns.text, include_captures: true)
      |> Enum.map(fn piece ->
        case Regex.run(~r/^%\{(\w+)\}$/, piece) do
          [_, name] -> {:part, name}
          _ -> {:text, piece}
        end
      end)

    assigns = assign(assigns, :pieces, pieces)

    # one line, and `phx-no-format`: any space the formatter adds between the pieces would be shown
    ~H"""
    <span phx-no-format><%= for piece <- @pieces do %><%= case piece do %><% {:text, text} -> %>{text}<% {:part, name} -> %><%= for part <- @part, part.name == name do %>{render_slot(part)}<% end %><% end %><% end %></span>
    """
  end

  @doc """
  A message: `kind` is `:error`, `:warn` or `:ok`. With `on_close` (a `Phoenix.LiveView.JS`) it
  carries a button that dismisses it; the flash messages use it.
  """
  attr :kind, :atom, default: :warn
  attr :id, :string, default: nil
  attr :on_close, :any, default: nil
  slot :inner_block, required: true

  def notice(assigns) do
    ~H"""
    <div
      id={@id}
      class={["cj-notice", notice_class(@kind), @on_close && "cj-notice-closable"]}
      role={if @kind == :error, do: "alert", else: "status"}
    >
      <span :if={@on_close}>{render_slot(@inner_block)}</span>
      {if !@on_close, do: render_slot(@inner_block)}
      <button
        :if={@on_close}
        type="button"
        class="cj-notice-close"
        aria-label={gettext("Close notice")}
        phx-click={@on_close}
      >
        ×
      </button>
    </div>
    """
  end

  defp notice_class(:error), do: "cj-error"
  defp notice_class(:ok), do: "cj-active"
  defp notice_class(:info), do: "cj-info"
  defp notice_class(_), do: "cj-warn"

  @doc "An empty state."
  slot :inner_block, required: true

  def empty(assigns) do
    ~H"""
    <div class="cj-card cj-empty">{render_slot(@inner_block)}</div>
    """
  end

  @doc "A page header: title, optional intro and an action slot."
  attr :title, :string, required: true
  attr :intro, :string, default: nil

  attr :level, :integer,
    default: 1,
    values: [1, 2],
    doc: "2 inside a screen that already has its h1"

  slot :actions

  def page_header(assigns) do
    ~H"""
    <header class="cj-page-head">
      <div>
        <.dynamic_tag tag_name={"h#{@level}"} class="cj-page-title">{@title}</.dynamic_tag>
        <p :if={@intro} class="cj-page-intro">{@intro}</p>
      </div>
      <div :if={@actions != []} class="cj-actions">{render_slot(@actions)}</div>
    </header>
    """
  end

  @doc "A split card: an ink aside and the main content."
  slot :aside, required: true
  slot :inner_block, required: true

  def split(assigns) do
    ~H"""
    <div class="cj-split">
      <aside class="cj-split-aside">{render_slot(@aside)}</aside>
      <div class="cj-split-main">{render_slot(@inner_block)}</div>
    </div>
    """
  end

  # ------------------------------------------------------------ lists that grow (UX2)
  # The screen keeps the state (filters in the URL, the open row, the cursor); these only draw it.

  @doc "The keyword search of a list. It goes inside the form that filters the list."
  attr :id, :string, required: true
  attr :name, :string, required: true
  attr :label, :string, required: true
  attr :value, :string, default: nil
  attr :placeholder, :string, default: nil

  def search_box(assigns) do
    ~H"""
    <div class="cj-list-search">
      <label for={@id} class="cj-sr-only">{@label}</label>
      <input
        id={@id}
        type="search"
        name={@name}
        value={@value}
        placeholder={@placeholder}
        phx-debounce="300"
      />
    </div>
    """
  end

  @doc "The selects of a list, in a row that wraps."
  slot :inner_block, required: true

  def filter_bar(assigns) do
    ~H"""
    <div class="cj-filter-bar">{render_slot(@inner_block)}</div>
    """
  end

  @doc """
  How many there are and what is filtering them: each chip is `%{label:, path:}`, the path being the
  list without that filter; `clear_path` is the list without any.
  """
  attr :id, :string, default: nil
  attr :text, :string, required: true, doc: "`3 claims`: the caller writes it with `ngettext`"
  attr :chips, :list, default: []
  attr :clear_path, :string, default: nil
  slot :extra, doc: "a mark after the chips, such as the overdue count"

  def count_line(assigns) do
    ~H"""
    <div id={@id} class="cj-count-line">
      <strong role="status">{@text}</strong>
      <.link
        :for={chip <- @chips}
        class="cj-filter-chip"
        patch={chip.path}
        aria-label={gettext("Remove the filter %{label}", label: chip.label)}
      >
        {chip.label} <span aria-hidden="true">×</span>
      </.link>
      <.link :if={@chips != [] && @clear_path} class="cj-clear" patch={@clear_path}>
        {gettext("Clear filters")}
      </.link>
      {render_slot(@extra)}
    </div>
    """
  end

  @doc """
  A row that opens in place: the summary is the button, the inner block is what it opens. The screen
  handles `event` (with the row `id` as `id`) and says which row is `open`.
  """
  attr :id, :string, required: true
  attr :open, :boolean, required: true
  attr :dom_id, :string, default: nil
  attr :event, :string, default: "toggle"
  attr :rest, :global
  slot :leading, doc: "a control beside the summary, such as a checkbox; not part of the button"
  slot :summary, required: true
  slot :inner_block, required: true

  def list_row(assigns) do
    ~H"""
    <div id={@dom_id} class={["cj-list-row", @open && "is-open"]} {@rest}>
      <div class="cj-list-head">
        <div :if={@leading != []} class="cj-list-leading">{render_slot(@leading)}</div>
        <button
          type="button"
          class="cj-list-summary"
          aria-expanded={to_string(@open)}
          phx-click={@event}
          phx-value-id={@id}
        >
          {render_slot(@summary)}
        </button>
      </div>
      <div :if={@open} class="cj-list-detail">{render_slot(@inner_block)}</div>
    </div>
    """
  end

  @doc "The pages of 20: the button while there is more, and how many are shown."
  attr :id, :string, default: nil
  attr :shown, :integer, required: true
  attr :total, :integer, required: true
  attr :more, :boolean, required: true
  attr :event, :string, default: "more"

  def more_button(assigns) do
    ~H"""
    <div class="cj-more">
      <button :if={@more} id={@id} type="button" class="cj-btn cj-btn-ghost" phx-click={@event}>
        {gettext("Show 20 more")}
      </button>
      <span>{gettext("Showing %{shown} of %{total}", shown: number(@shown), total: number(@total))}</span>
    </div>
    """
  end

  @doc "The counters of a list by type: each tile is `%{id:, label:, count:, path:, selected:}`."
  attr :tiles, :list, required: true

  def tiles(assigns) do
    ~H"""
    <nav class="cj-tiles" aria-label={gettext("Type")}>
      <.link
        :for={tile <- @tiles}
        id={tile.id}
        class="cj-tile"
        patch={tile.path}
        aria-current={tile.selected && "true"}
      >
        <span class="cj-label">{tile.label}</span>
        <strong>{number(tile.count)}</strong>
      </.link>
    </nav>
    """
  end
end
