defmodule TejenteWeb.Layouts do
  @moduledoc """
  This module holds layouts and related functionality
  used by your application.
  """
  use TejenteWeb, :html

  alias TejenteWeb.Cajetin

  # Embed all files in layouts/* within this module.
  # The default root.html.heex file contains the HTML
  # skeleton of your application, namely HTML headers
  # and other static content.
  embed_templates "layouts/*"

  @doc "The product mark: logo and name. The name is provisional and lives only here."
  attr :class, :string, default: nil

  def brand(assigns) do
    ~H"""
    <div class={["tj-brand", @class]}>
      <img src={~p"/images/tejente.svg"} alt="" width="36" height="36" />
      <span>TEJENTE</span>
    </div>
    """
  end

  @doc """
  The release metadata (SPRINT-047): full version, build number and commit, as the running app
  was built. Shown to a signed-in user in the account screen; absent values are omitted.
  """
  def build_info(assigns) do
    info = TejenteWeb.BuildInfo.info()
    assigns = assign(assigns, info: info, commit: short_commit(info.commit))

    ~H"""
    <section id="build-info" class="cj-card" aria-label={gettext("Version")}>
      <div class="cj-pad cj-stack">
        <h2 class="font-bold">{gettext("Version")}</h2>
        <dl class="cj-build-info">
          <div class="cj-cell">
            <dt class="cj-label">{gettext("Version")}</dt>
            <dd id="build-version" class="font-bold">{@info.full}</dd>
          </div>
          <div :if={@info.build_number} class="cj-cell">
            <dt class="cj-label">{gettext("Build")}</dt>
            <dd id="build-number" class="font-bold">{@info.build_number}</dd>
          </div>
          <div :if={@info.commit} class="cj-cell">
            <dt class="cj-label">{gettext("Commit")}</dt>
            <dd id="build-commit" class="font-bold" title={@info.commit}><code>{@commit}</code></dd>
          </div>
        </dl>
      </div>
    </section>
    """
  end

  defp short_commit(nil), do: nil
  defp short_commit(commit) when byte_size(commit) > 7, do: binary_part(commit, 0, 7)
  defp short_commit(commit), do: commit

  @doc "The layout of the screens before a network is chosen: sign-in, registration, picker."
  attr :flash, :map, required: true
  attr :current_actor, :any, default: nil
  attr :width, :atom, default: :narrow, values: [:narrow, :wide]
  attr :chrome, :boolean, default: true, doc: "false for the centered access cards"
  attr :legal_pending, :integer, default: nil, doc: "LT14: the publication to accept, if any"
  attr :return_to, :string, default: nil, doc: "where the notice comes back to"
  slot :inner_block, required: true

  def access(assigns) do
    ~H"""
    <div class={["cj", !@chrome && "cj-access-page"]}>
      <header :if={@chrome} class="cj-header">
        <.brand class="cj-brand" />
        <div class="cj-nav" style="padding: 18px 22px; justify-content: flex-end; gap: 16px">
          <.link
            :if={Tejente.Shared.Authorization.allowed?(@current_actor, "networks.network.list")}
            navigate="/admin/networks"
          >
            {gettext("Manage networks")}
          </.link>
          <.link
            :if={Tejente.Shared.Authorization.allowed?(@current_actor, "knowledge.ai_cost.read")}
            navigate="/admin/ai-costs"
          >
            {gettext("AI costs")}
          </.link>
          <.link
            :if={@current_actor && @current_actor.kind == :user}
            navigate="/networks"
          >
            {gettext("My networks")}
          </.link>
          <.link :if={@current_actor && @current_actor.kind == :user} href="/log-out" method="delete">
            {gettext("Sign out")}
          </.link>
        </div>
      </header>
      <.legal_notice :if={@legal_pending} number={@legal_pending} return_to={@return_to} />
      <.flash_group flash={@flash} />
      <main class={["cj-main", @width == :wide && "cj-main-wide"]}>{render_slot(@inner_block)}</main>
    </div>
    """
  end

  @doc """
  The layout of a network screen (UX4): brand, network name, the grid icon that leads back to the menu,
  the name of the section, the language dropdown (UX5) and the member's avatar, which leads to the account.
  `active` is the section of the screen; `:menu` is the menu itself. `current_path` is the address the
  language dropdown comes back to.
  """
  attr :flash, :map, required: true
  attr :network, :string, required: true
  attr :network_name, :string, required: true
  attr :member_name, :string, required: true

  attr :active, :atom,
    required: true,
    values:
      ~w(menu decide connect activity explore today claims documents work cases skills entities pointers
         secrets forms contribute admin)a

  attr :inbox_count, :integer, default: 0
  attr :read_only, :boolean, default: false
  attr :ai_key_alert, :atom, default: nil, values: [nil, :missing, :failing, :spent, :capped]
  attr :ends_at, :any, default: nil
  attr :indexing, :string, default: nil, doc: "NI23: `words`, `meaning` or `failed`"
  attr :legal_pending, :integer, default: nil, doc: "LT14: the publication to accept, if any"
  attr :current_path, :string, default: nil
  slot :inner_block, required: true

  def net(assigns) do
    ~H"""
    <div class="cj cj-net" data-network={@network}>
      <header class="cj-header">
        <.brand class="cj-brand" />
        <.link
          id="net-name"
          class="cj-netname"
          navigate={~p"/networks?todas=1"}
          aria-label={gettext("Current network: %{name}. Switch network", name: @network_name)}
        >
          <span class="cj-net-label">{gettext("Network")}</span>
          <span class="cj-net-name">{@network_name} <span aria-hidden="true">▾</span></span>
        </.link>
        <.menu_button path={~p"/n/#{@network}"} current={@active == :menu} />
        <p :if={@active != :menu} id="net-section" class="cj-section">
          {section_name(@active)}
          <span :if={@active == :decide and @inbox_count > 0} class="cj-count">{@inbox_count}</span>
        </p>
        <.language_menu return_to={@current_path || ~p"/n/#{@network}"} />
        <.link
          id="account"
          class="cj-account"
          navigate={~p"/settings?#{[net: @network]}"}
          aria-label={gettext("%{name}: account settings", name: @member_name)}
        >
          <span class="cj-avatar" aria-hidden="true">{initials(@member_name)}</span>
          <span class="cj-account-name">{@member_name}</span>
        </.link>
      </header>
      <div :if={@read_only} class="cj-readonly" role="status">
        ! {gettext(
          "This network is suspended: you can read, but not propose or decide until it resumes."
        )}
      </div>
      <div :if={@ends_at} id="network-ends" class="cj-readonly" role="status">
        ! {gettext(
          "This network will be deleted on %{day}, with everything in it. It cannot be undone. If you need more time, ask whoever runs this Tejente.",
          day: TejenteWeb.Format.date(@ends_at)
        )}
        <.link id="network-ends-export" navigate={~p"/n/#{@network}/settings/export"}>
          {gettext("Export your network")}
        </.link>
      </div>
      <div :if={@indexing} id="network-indexing" class="cj-readonly" role="status">
        ! {indexing_text(@indexing)}
      </div>
      <div :if={@ai_key_alert} id="ai-key-alert" class="cj-readonly" role="status">
        ! {ai_key_alert(@ai_key_alert)}
        <.link navigate={~p"/n/#{@network}/settings/ai"}>{gettext("Set the key")}</.link>
      </div>
      <.legal_notice
        :if={@legal_pending}
        number={@legal_pending}
        return_to={@current_path || ~p"/n/#{@network}"}
      />
      <.flash_group flash={@flash} />
      <main class="cj-main">{render_slot(@inner_block)}</main>
    </div>
    """
  end

  # LT14: it blocks nothing, and stays until it is accepted. A plain POST: the answer comes back to the page
  attr :number, :integer, required: true
  attr :return_to, :string, required: true

  defp legal_notice(assigns) do
    ~H"""
    <section
      id="legal-pending"
      class="cj-readonly cj-legal-pending"
      aria-label={gettext("Terms and privacy")}
    >
      <.legal_notice_sentence />
      <form id="legal-accept" action={~p"/legal/accept"} method="post" data-submit-once>
        <input type="hidden" name="_csrf_token" value={get_csrf_token()} />
        <input type="hidden" name="number" value={@number} />
        <input type="hidden" name="locale" value={Gettext.get_locale(TejenteWeb.Gettext)} />
        <input type="hidden" name="return_to" value={@return_to} />
        <Cajetin.button type="submit">{gettext("Accept")}</Cajetin.button>
      </form>
    </section>
    """
  end

  # one line per part, and `phx-no-format`: a space added around a link would be shown before the full stop
  defp legal_notice_sentence(assigns) do
    ~H"""
    <Cajetin.sentence
      text={
        gettext("! Your account has not accepted the %{terms} and the %{privacy} in force.",
          terms: "%{terms}",
          privacy: "%{privacy}"
        )
      }
      phx-no-format
    >
      <:part name="terms"><.link href={~p"/legal/terms"} target="_blank">{gettext("terms of use")}</.link></:part>
      <:part name="privacy"><.link href={~p"/legal/privacy"} target="_blank">{gettext("privacy policy")}</.link></:part>
    </Cajetin.sentence>
    """
  end

  defp indexing_text("failed"),
    do:
      gettext(
        "The search could not be built after the import, so it finds less. Ask whoever runs this Tejente."
      )

  defp indexing_text(_),
    do: gettext("The search is still being built after the import: answers may be incomplete.")

  defp ai_key_alert(:missing),
    do:
      gettext(
        "The network is not fully set up: it needs its own OpenRouter key, and until it has one its AI does not work."
      )

  defp ai_key_alert(:failing),
    do: gettext("The OpenRouter key of the network does not work, so its AI is stopped.")

  defp ai_key_alert(:spent),
    do: gettext("The AI credit of this network is spent, so its AI is stopped.")

  defp ai_key_alert(:capped),
    do:
      gettext(
        "The monthly AI limit of the instance has been reached, so the AI of this network is stopped."
      )

  @doc """
  The layout of the pages of the platform accounts (WB20): brand, the instance and its host (no network
  selector), the grid icon that leads to `/admin`, the name of the section, the language dropdown and the
  account. `active` is the section of the page; `:menu` is the menu itself.
  """
  attr :flash, :map, required: true
  attr :account_name, :string, required: true
  attr :administers?, :boolean, required: true, doc: "false for who only operates it"
  attr :current_path, :string, default: nil

  attr :active, :atom,
    required: true,
    values: ~w(menu networks costs outbox settings email system)a

  attr :width, :atom, default: :narrow, values: [:narrow, :wide]
  slot :inner_block, required: true

  def instance(assigns) do
    ~H"""
    <div class="cj cj-net">
      <header class="cj-header">
        <.brand class="cj-brand" />
        <span id="instance-name" class="cj-netname">
          <span class="cj-net-label">{gettext("Instance")}</span>
          <span class="cj-net-name">{TejenteWeb.Setup.host()}</span>
        </span>
        <.menu_button path={~p"/admin"} current={@active == :menu} />
        <p :if={@active != :menu} id="net-section" class="cj-section">
          {instance_section_name(@active)}
        </p>
        <.language_menu return_to={@current_path || ~p"/admin"} />
        <.link
          id="account"
          class="cj-account"
          navigate={~p"/settings"}
          aria-label={gettext("%{name}: account settings", name: @account_name)}
        >
          <span class="cj-avatar" aria-hidden="true">{initials(@account_name)}</span>
          <span class="cj-account-name">
            {@account_name}
            <span class="cj-account-role">
              {if @administers?,
                do: gettext("Instance administration"),
                else: gettext("Operations")}
            </span>
          </span>
        </.link>
      </header>
      <.flash_group flash={@flash} />
      <main class={["cj-main", @width == :wide && "cj-main-wide"]}>{render_slot(@inner_block)}</main>
    </div>
    """
  end

  defp instance_section_name(:networks), do: gettext("Networks")
  defp instance_section_name(:costs), do: gettext("AI costs")
  defp instance_section_name(:outbox), do: gettext("Event delivery")
  defp instance_section_name(:settings), do: pgettext("instance menu", "Settings")
  defp instance_section_name(:email), do: gettext("E-mail")
  defp instance_section_name(:system), do: gettext("System check")

  # The grid icon that leads back to a menu: of a network or of the instance.
  attr :path, :string, required: true
  attr :current, :boolean, required: true

  defp menu_button(assigns) do
    ~H"""
    <.link
      id="nav-menu"
      class="cj-menu-btn"
      navigate={@path}
      aria-current={@current && "page"}
      aria-label={gettext("Go to the menu")}
      title={gettext("Go to the menu")}
    >
      <svg width="24" height="24" viewBox="0 0 24 24" aria-hidden="true" focusable="false">
        <path fill="currentColor" d="M3 3h8v8H3z M13 3h8v8h-8z M3 13h8v8H3z M13 13h8v8h-8z" />
      </svg>
    </.link>
    """
  end

  defp section_name(:decide), do: gettext("Decide")
  defp section_name(:connect), do: gettext("Connect")
  defp section_name(:activity), do: gettext("Activity")
  defp section_name(:explore), do: gettext("Explore")
  defp section_name(:today), do: gettext("Today")
  defp section_name(:claims), do: gettext("Claims")
  defp section_name(:documents), do: gettext("Documents")
  defp section_name(:work), do: gettext("Work")
  defp section_name(:cases), do: gettext("Cases")
  defp section_name(:skills), do: "Skills"
  defp section_name(:entities), do: gettext("Entities")
  defp section_name(:pointers), do: gettext("Pointers")
  defp section_name(:secrets), do: gettext("Secrets")
  defp section_name(:forms), do: gettext("Forms")
  defp section_name(:contribute), do: gettext("Contribute")
  defp section_name(:admin), do: gettext("Administration")

  # A native popover: it opens with the keyboard and closes with Escape or a click outside, with no script.
  # Choosing is a plain POST to `/language`, since only a request can write the session.
  attr :return_to, :string, required: true

  defp language_menu(assigns) do
    current = Gettext.get_locale(TejenteWeb.Gettext)
    options = TejenteWeb.Locale.options()

    assigns =
      assign(assigns,
        current: current,
        options: options,
        current_name:
          Enum.find_value(options, current, fn {code, name} -> code == current && name end)
      )

    ~H"""
    <div class="cj-langdrop">
      <button type="button" id="lang-button" class="cj-lang-button" popovertarget="lang-menu">
        <span class="cj-net-label">{gettext("Language")}</span>
        <span class="cj-net-name">{@current_name} <span aria-hidden="true">▾</span></span>
      </button>
      <div id="lang-menu" class="cj-lang-menu" popover="auto">
        <form id="lang-form" action={~p"/language"} method="post">
          <input type="hidden" name="_csrf_token" value={get_csrf_token()} />
          <input type="hidden" name="return_to" value={@return_to} />
          <button
            :for={{code, name} <- @options}
            type="submit"
            name="locale"
            value={code}
            lang={code}
            aria-current={code == @current && "true"}
          >
            <span class="cj-lang-check" aria-hidden="true">{if code == @current, do: "✓"}</span>
            {name}
          </button>
        </form>
      </div>
    </div>
    """
  end

  @doc "The letters of the avatar of a member."
  def initials(name) do
    name
    |> String.split(~r/[\s._-]+/u, trim: true)
    |> Enum.take(2)
    |> Enum.map_join(&String.first/1)
    |> String.upcase()
  end

  @doc "`role:site-manager` → `Site manager`; no roles → `Member`."
  def role_label([]), do: gettext("Member")

  def role_label([role | _]) do
    role |> String.replace_prefix("role:", "") |> String.replace("-", " ") |> String.capitalize()
  end

  @doc """
  Shows the flash group with standard titles and content.

  ## Examples

      <.flash_group flash={@flash} />
  """
  attr :flash, :map, required: true, doc: "the map of flash messages"
  attr :id, :string, default: "flash-group", doc: "the optional id of flash container"

  def flash_group(assigns) do
    ~H"""
    <div id={@id} class="cj-flashes" aria-live="polite">
      <Cajetin.notice
        :if={msg = Phoenix.Flash.get(@flash, :info)}
        id="flash-info"
        kind={:ok}
        on_close={JS.push("lv:clear-flash", value: %{key: :info}) |> JS.hide(to: "#flash-info")}
      >
        ✓ {msg}
      </Cajetin.notice>
      <Cajetin.notice
        :if={msg = Phoenix.Flash.get(@flash, :error)}
        id="flash-error"
        kind={:error}
        on_close={JS.push("lv:clear-flash", value: %{key: :error}) |> JS.hide(to: "#flash-error")}
      >
        ! {msg}
      </Cajetin.notice>

      <div
        id="client-error"
        class="cj-notice cj-error cj-flash"
        role="alert"
        hidden
        phx-disconnected={JS.remove_attribute("hidden", to: "#client-error")}
        phx-connected={JS.set_attribute({"hidden", ""}, to: "#client-error")}
      >
        ! {gettext("We can't find the connection. Trying to reconnect…")}
      </div>

      <div
        id="server-error"
        class="cj-notice cj-error cj-flash"
        role="alert"
        hidden
        phx-disconnected={JS.remove_attribute("hidden", to: "#server-error")}
        phx-connected={JS.set_attribute({"hidden", ""}, to: "#server-error")}
      >
        ! {gettext("Something went wrong. Trying to reconnect…")}
      </div>
    </div>
    """
  end
end
