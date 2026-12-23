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
      <.flash_group flash={@flash} />
      <main class={["cj-main", @width == :wide && "cj-main-wide"]}>{render_slot(@inner_block)}</main>
    </div>
    """
  end

  @doc """
  The layout of a network screen (UX1): brand, network name, the four sections and the member's
  avatar, which leads to the account. `active` is `:connect`, `:decide`, `:activity`, `:explore`
  or `:admin` (no section marked). At phone width the sections become a bottom bar.
  """
  attr :flash, :map, required: true
  attr :network, :string, required: true
  attr :network_name, :string, required: true
  attr :member_name, :string, required: true
  attr :active, :atom, required: true
  attr :inbox_count, :integer, default: 0
  attr :read_only, :boolean, default: false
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
        <nav class="cj-nav" aria-label={gettext("Sections")}>
          <.section id="nav-connect" path={~p"/n/#{@network}/connect"} current={@active == :connect}>
            {gettext("Connect")}
          </.section>
          <.section id="nav-decide" path={~p"/n/#{@network}"} current={@active == :decide}>
            {gettext("Decide")} <span :if={@inbox_count > 0} class="cj-count">{@inbox_count}</span>
          </.section>
          <.section
            id="nav-activity"
            path={~p"/n/#{@network}/activity"}
            current={@active == :activity}
          >
            {gettext("Activity")}
          </.section>
          <.section id="nav-explore" path={~p"/n/#{@network}/explore"} current={@active == :explore}>
            {gettext("Explore")}
          </.section>
        </nav>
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
      <.flash_group flash={@flash} />
      <main class="cj-main">{render_slot(@inner_block)}</main>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :path, :string, required: true
  attr :current, :boolean, required: true
  slot :inner_block, required: true

  defp section(assigns) do
    ~H"""
    <.link id={@id} navigate={@path} aria-current={@current && "page"}>
      {render_slot(@inner_block)}
    </.link>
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
