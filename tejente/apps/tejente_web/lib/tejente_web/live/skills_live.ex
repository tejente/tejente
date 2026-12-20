defmodule TejenteWeb.SkillsLive do
  @moduledoc """
  Skills (SK29, plan `2026-12-17-skill-library.md` section 12): the panel of the skill library, the web as a
  control room. For who can decide in an area it lists the skills with their official version and level, who
  carries each version, which agents are late and by when they should have it, who has not installed it, the
  versions waiting for approval and the archived skills. For everybody else it is the catalog and nothing more:
  no names, no pending versions, no archived skills. A skill of an area the person does not see is not there.

  The skill of the network (SS1, ADR-083) has no area and is in the catalog of every member; only network admins
  see its detail.

  It only reads: the owner decides with their agent (`decide`, `skill archive`). Everything comes from the
  `Panel` use case, which applies the permissions by area; this screen shows what it answers. A deadline only
  points: nothing here, or anywhere else, blocks anybody for lacking a skill.
  """
  use TejenteWeb, :live_view

  alias Tejente.Knowledge.Skills.Application.Panel
  alias Tejente.Networks.Memberships.Application.ListDirectory
  alias TejenteWeb.{Cajetin, Format, Net}

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(page_title: gettext("Skills"), error: nil, panel: empty_panel(), names: %{})
     |> people()
     |> load()}
  end

  @impl true
  def handle_info({:network_changed, _}, socket), do: {:noreply, load(socket)}
  def handle_info(_message, socket), do: {:noreply, socket}

  defp empty_panel,
    do: %{today: Date.utc_today(), decides: false, skills: [], pending: [], archived: []}

  defp load(socket) do
    case Net.run(socket, :skill_read, &Panel.run/3, %{}) do
      {:ok, panel} -> assign(socket, panel: panel, error: nil)
      {:error, error} -> assign(socket, panel: empty_panel(), error: Net.message(error))
    end
  end

  # Names of the people of the network, to show a person instead of an id.
  defp people(socket) do
    input = %{actor: socket.assigns.current_actor, network: socket.assigns.network}

    case ListDirectory.run(input) do
      {:ok, %{members: members}} ->
        assign(socket, names: Map.new(members, &{&1.actor_id, &1.name}))

      _ ->
        socket
    end
  end

  defp who(names, id), do: Map.get(names, id, id)

  defp agents_text(agents, names),
    do: Enum.map_join(agents, ", ", fn a -> "#{a.agent} (#{who(names, a.actor)})" end)

  # the panel is for whoever decides in some area; the rest see the catalog
  defp decides?(panel), do: panel.decides

  defp level_mark(:required), do: {"●", pgettext("skill level", "required"), "cj-warn"}
  defp level_mark(:recommended), do: {"○", pgettext("skill level", "recommended"), "cj-todo"}
  defp level_mark(_optional), do: {"–", pgettext("skill level", "optional"), "cj-expired"}

  defp date(nil), do: nil
  defp date(%Date{} = date), do: Format.date(date)
  defp date(%DateTime{} = at), do: Format.date(at)

  defp with_carriers(skills), do: Enum.filter(skills, &(&1.carriers != []))
  defp behind_rows(skills), do: for(s <- skills, b <- s.behind, do: {s, b})
  defp missing_rows(skills), do: Enum.filter(skills, &(&1.missing != []))

  attr :level, :atom, required: true

  defp level_badge(assigns) do
    {symbol, word, kind} = level_mark(assigns.level)
    assigns = assign(assigns, symbol: symbol, word: word, kind: kind)

    ~H"""
    <span class={["cj-mark", @kind]} data-level={@level}>{@symbol} {@word}</span>
    """
  end

  attr :deadline, :any, required: true
  attr :overdue, :boolean, default: false

  defp deadline_mark(assigns) do
    ~H"""
    <%= cond do %>
      <% @deadline == nil -> %>
        <span class="cj-small">{gettext("No deadline")}</span>
      <% @overdue -> %>
        <span class="cj-mark cj-warn" data-overdue="true">
          ! {gettext("overdue")} · {date(@deadline)}
        </span>
      <% true -> %>
        {date(@deadline)}
    <% end %>
    """
  end

  @impl true
  def render(assigns) do
    assigns = assign(assigns, decides: decides?(assigns.panel))

    ~H"""
    <Layouts.net flash={@flash} active={:explore} {net_assigns(assigns)}>
      <Cajetin.page_header
        title="Skills"
        intro={
          if @decides,
            do:
              gettext(
                "The skills of your areas: which version is the official one, who carries it, who is late and what waits for your approval. Here you supervise; you decide from your agent."
              ),
            else:
              gettext(
                "The skills your agents can install, with their official version. None of this blocks your work."
              )
        }
      />

      <Cajetin.notice :if={@error} kind={:warn}>! {@error}</Cajetin.notice>

      <section id="skills-catalog" aria-labelledby="skills-catalog-title">
        <div class="cj-section-head mt-8 mb-3">
          <h2 id="skills-catalog-title">{gettext("Skills of the network")}</h2>
        </div>
        <Cajetin.empty :if={@panel.skills == []}>
          <span id="skills-empty">
            {gettext("There are no skills yet in the areas you see.")}
          </span>
        </Cajetin.empty>
        <div :if={@panel.skills != []} class="cj-table-wrap">
          <table class="cj-table">
            <thead>
              <tr>
                <th>{gettext("Skill")}</th>
                <th>{gettext("Level")}</th>
                <th>{gettext("Official version")}</th>
                <th :if={@decides}>{gettext("Beta")}</th>
                <th :if={@decides}>{gettext("Deadline")}</th>
                <th :if={@decides}>{gettext("Agents")}</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={s <- @panel.skills} id={"skill-#{s.id}"} data-skill={s.name}>
                <td>
                  <strong>{s.name}</strong>
                  <div class="cj-small">{s.area || gettext("Network-wide")}</div>
                </td>
                <td><.level_badge level={s.level} /></td>
                <td>
                  <%= if s.latest do %>
                    {s.latest.version}
                  <% else %>
                    <span class="cj-small">{gettext("No approved version")}</span>
                  <% end %>
                </td>
                <td :if={@decides}>
                  <%= if s.detail and s.beta do %>
                    {s.beta.version}
                  <% else %>
                    <span class="cj-small">—</span>
                  <% end %>
                </td>
                <td :if={@decides}>
                  <%= if s.detail and s.level == :required do %>
                    <.deadline_mark deadline={s.deadline} overdue={s.overdue} />
                  <% else %>
                    <span class="cj-small">—</span>
                  <% end %>
                </td>
                <td :if={@decides}>
                  <%= if s.detail do %>
                    {agent_count(s)}
                  <% else %>
                    <span class="cj-small" data-unmeasured>—</span>
                  <% end %>
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </section>

      <p :if={not @decides} id="skills-catalog-only" class="cj-small">
        {gettext(
          "You only see the catalog. Who carries it, the delays and the versions to approve are seen by whoever decides in the area."
        )}
      </p>

      <%= if @decides do %>
        <section id="skills-carriers" aria-labelledby="skills-carriers-title">
          <div class="cj-section-head mt-8 mb-3">
            <h2 id="skills-carriers-title">{gettext("Who carries each version")}</h2>
          </div>
          <Cajetin.empty :if={with_carriers(@panel.skills) == []}>
            <span id="skills-carriers-empty">
              {gettext(
                "No agent of the areas where you decide has reported yet which version it carries."
              )}
            </span>
          </Cajetin.empty>
          <div :if={with_carriers(@panel.skills) != []} class="cj-table-wrap">
            <table class="cj-table">
              <thead>
                <tr>
                  <th>{gettext("Skill")}</th>
                  <th>{gettext("Version")}</th>
                  <th>{gettext("Agents")}</th>
                </tr>
              </thead>
              <tbody>
                <%= for s <- with_carriers(@panel.skills), c <- s.carriers do %>
                  <tr data-skill={s.name} data-version={c.version}>
                    <td><strong>{s.name}</strong></td>
                    <td>
                      {c.version}
                      <span :if={c.retired} class="cj-mark cj-warn">! {gettext("retired")}</span>
                    </td>
                    <td>
                      {agents_text(c.agents, @names)}
                    </td>
                  </tr>
                <% end %>
              </tbody>
            </table>
          </div>
        </section>

        <section id="skills-behind" aria-labelledby="skills-behind-title">
          <div class="cj-section-head mt-8 mb-3">
            <h2 id="skills-behind-title">{gettext("Late agents")}</h2>
          </div>
          <Cajetin.empty :if={behind_rows(@panel.skills) == []}>
            <span id="skills-behind-empty">
              {gettext("No agent is late in the areas where you decide.")}
            </span>
          </Cajetin.empty>
          <div :if={behind_rows(@panel.skills) != []} class="cj-table-wrap">
            <table class="cj-table">
              <thead>
                <tr>
                  <th>{gettext("Skill")}</th>
                  <th>{gettext("Agent")}</th>
                  <th>{gettext("Carries")}</th>
                  <th>{gettext("Offered")}</th>
                  <th>{gettext("Deadline")}</th>
                </tr>
              </thead>
              <tbody>
                <tr :for={{s, b} <- behind_rows(@panel.skills)} data-skill={s.name}>
                  <td><strong>{s.name}</strong></td>
                  <td>{b.agent} ({who(@names, b.actor)})</td>
                  <td>{b.version}</td>
                  <td>{b.offered || "—"}</td>
                  <td><.deadline_mark deadline={b.due} overdue={b.overdue} /></td>
                </tr>
              </tbody>
            </table>
          </div>
        </section>

        <section id="skills-missing" aria-labelledby="skills-missing-title">
          <div class="cj-section-head mt-8 mb-3">
            <h2 id="skills-missing-title">{gettext("People who have not installed it")}</h2>
          </div>
          <Cajetin.empty :if={missing_rows(@panel.skills) == []}>
            <span id="skills-missing-empty">
              {gettext("Nobody is without the skill in the areas where you decide.")}
            </span>
          </Cajetin.empty>
          <div :if={missing_rows(@panel.skills) != []} class="cj-table-wrap">
            <table class="cj-table">
              <thead>
                <tr>
                  <th>{gettext("Skill")}</th>
                  <th>{gettext("People")}</th>
                </tr>
              </thead>
              <tbody>
                <tr :for={s <- missing_rows(@panel.skills)} data-skill={s.name}>
                  <td><strong>{s.name}</strong></td>
                  <td>{Enum.map_join(s.missing, ", ", &who(@names, &1))}</td>
                </tr>
              </tbody>
            </table>
          </div>
        </section>

        <section id="skills-pending" aria-labelledby="skills-pending-title">
          <div class="cj-section-head mt-8 mb-3">
            <h2 id="skills-pending-title">{gettext("Versions to approve")}</h2>
          </div>
          <Cajetin.empty :if={@panel.pending == []}>
            <span id="skills-pending-empty">
              {gettext("There are no versions waiting for your approval.")}
            </span>
          </Cajetin.empty>
          <div :if={@panel.pending != []} class="cj-table-wrap">
            <table class="cj-table">
              <thead>
                <tr>
                  <th>{gettext("Skill")}</th>
                  <th>{gettext("Version")}</th>
                  <th>{gettext("Published by")}</th>
                  <th>{gettext("On")}</th>
                  <th>{gettext("Identifier")}</th>
                </tr>
              </thead>
              <tbody>
                <tr :for={v <- @panel.pending} data-skill={v.name} data-version={v.version}>
                  <td>
                    <strong>{v.name}</strong><div class="cj-small">{v.area}</div>
                  </td>
                  <td>
                    {v.version}
                    <div :if={v.skill_archived} class="cj-small" data-archived-pending>
                      {gettext("Archived skill: reactivate it before approving this version.")}
                    </div>
                  </td>
                  <td>{who(@names, v.published_by)}</td>
                  <td>{date(v.published_at)}</td>
                  <td><code class="cj-key-prefix">{v.id}</code></td>
                </tr>
              </tbody>
            </table>
          </div>
          <p class="cj-small">
            {gettext("They are approved or rejected from your agent, with their identifier.")}
          </p>
        </section>

        <section id="skills-archived" aria-labelledby="skills-archived-title">
          <div class="cj-section-head mt-8 mb-3">
            <h2 id="skills-archived-title">{gettext("Archived skills")}</h2>
          </div>
          <Cajetin.empty :if={@panel.archived == []}>
            <span id="skills-archived-empty">{gettext("There are no archived skills.")}</span>
          </Cajetin.empty>
          <div :if={@panel.archived != []} class="cj-table-wrap">
            <table class="cj-table">
              <thead>
                <tr>
                  <th>{gettext("Skill")}</th>
                  <th>{gettext("Archived by")}</th>
                  <th>{gettext("On")}</th>
                  <th>{gettext("Reason")}</th>
                </tr>
              </thead>
              <tbody>
                <tr :for={s <- @panel.archived} data-skill={s.name}>
                  <td>
                    <strong>{s.name}</strong><div class="cj-small">
                      {s.area || gettext("Network-wide")}
                    </div>
                  </td>
                  <td>{who(@names, s.archived_by)}</td>
                  <td>{date(s.archived_at)}</td>
                  <td>{s.archive_reason || "—"}</td>
                </tr>
              </tbody>
            </table>
          </div>
        </section>
      <% end %>
    </Layouts.net>
    """
  end

  defp agent_count(s), do: s.carriers |> Enum.map(&length(&1.agents)) |> Enum.sum()
end
