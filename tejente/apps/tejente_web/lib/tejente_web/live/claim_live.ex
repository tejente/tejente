defmodule TejenteWeb.ClaimLive do
  @moduledoc """
  The page of one claim (WB8, VF1, mock-ups Ficha and FichaMovil): the claim with its strip, the
  change waiting for the owner, what it relies on and what depends on it, its history (with the
  reader's own questions, never those of others), and the actions each member may take: follow,
  dispute, propose a change; the owner of the area also renews or archives, and who may take back a recent archive or
  rejection undoes it (ADR-135). The use cases decide; the buttons only appear where `Me.decides` says they will work. A claim taken from a document shows its
  citations to who may read it (EV16, EV17).
  """
  use TejenteWeb, :live_view

  alias Tejente.Knowledge.Claims.Application.{Decide, Undo}
  alias Tejente.Knowledge.Disputes.Application.Dispute
  alias Tejente.Knowledge.History.Application.{History, Trace}
  alias Tejente.Knowledge.Search.Application.{ClaimUsage, GetClaim}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Subscriptions.Application.{ListSubscriptions, Subscribe}
  alias TejenteWeb.{Cajetin, Citations, ClaimHistory, ClaimReason, Directory, Format, Net}

  # How many of each side show before «N más».
  @shown 5

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    case load(socket, id) do
      {:ok, socket} ->
        {:ok,
         assign(socket,
           page_title: gettext("Claim"),
           source: nil,
           simulation: nil,
           disputing: false,
           more: MapSet.new(),
           info: nil,
           error: nil
         )}

      :error ->
        {:ok,
         socket
         |> put_flash(:error, gettext("You cannot find that claim."))
         |> push_navigate(to: "/n/#{socket.assigns.network}/explore")}
    end
  end

  defp load(socket, id) do
    with {:ok, claim} <- Net.run(socket, :claim_read, &GetClaim.run/3, %{id: id}),
         {:ok, history} <- history(socket, id),
         {:ok, trace} <-
           Net.run(socket, :claim_read, &Trace.run/3, %{id: id, direction: :both, depth: 1}),
         {:ok, usage} <- Net.run(socket, :claim_read, &ClaimUsage.run/3, %{id: id}) do
      names = Directory.names(socket.assigns.current_actor, socket.assigns.network)

      {:ok,
       assign(socket,
         claim: claim,
         citations: Citations.load(socket, id),
         names: names,
         lines: ClaimHistory.lines(history.entries, usage.mine, names),
         answered: usage.answered,
         relies_on: side(trace.nodes, :up),
         dependents: side(trace.nodes, :down),
         followed: followed(socket, id),
         owns: claim.area in socket.assigns.me.decides,
         undo: undo(socket, id)
       )}
    else
      _ -> :error
    end
  end

  # what the member could take back right now, or nil
  defp undo(socket, id) do
    case Net.run(socket, :claim_decide, &Undo.available/3, %{id: id}) do
      {:ok, undo} -> undo
      _ -> nil
    end
  end

  defp history(socket, id) do
    read = &History.run(&1, &2, &3, %{detail: true})
    Net.run(socket, :claim_read, read, %{id: id})
  end

  # One side of the graph: the claims the reader can see, and how many they cannot.
  defp side(nodes, direction) do
    {hidden, shown} =
      nodes
      |> Enum.filter(&(&1.direction == direction and &1.depth == 1))
      |> Enum.split_with(&Map.get(&1, :hidden, false))

    %{nodes: shown, hidden: length(hidden)}
  end

  defp followed(socket, id) do
    case Net.run(socket, :claim_subscribe, &ListSubscriptions.run/3, %{}) do
      {:ok, %{subscriptions: mine}} ->
        Enum.find_value(mine, &(&1.target[:claim] == id && &1.id))

      _ ->
        nil
    end
  end

  defp reload(socket) do
    case load(socket, socket.assigns.claim.id) do
      {:ok, socket} -> socket
      :error -> socket
    end
  end

  @impl true
  def handle_info({:network_changed, _}, socket), do: {:noreply, reload(socket)}
  def handle_info(_message, socket), do: {:noreply, socket}

  @impl true
  def handle_event("toggle_dispute", _params, socket),
    do: {:noreply, assign(socket, disputing: !socket.assigns.disputing, error: nil)}

  def handle_event("more", %{"side" => side}, socket),
    do: {:noreply, assign(socket, more: MapSet.put(socket.assigns.more, side))}

  def handle_event("open_source", _params, socket) do
    case Net.run(socket, :claim_read, &History.run/3, %{
           id: socket.assigns.claim.id,
           open_source: true
         }) do
      {:ok, %{source: source}} -> {:noreply, assign(socket, :source, source)}
      {:error, error} -> {:noreply, assign(socket, :error, Net.message(error))}
    end
  end

  def handle_event("download_citation", params, socket) do
    case Citations.download(socket, socket.assigns.claim.id, params) do
      {:ok, socket} -> {:noreply, socket}
      {:gone, citations} -> {:noreply, assign(socket, citations: citations)}
    end
  end

  def handle_event("dispute", %{"dispute" => %{"reason" => reason}}, socket) do
    reason = String.trim(reason)

    if reason == "" do
      {:noreply, assign(socket, error: gettext("Write the reason."), info: nil)}
    else
      cmd = %{id: socket.assigns.claim.id, type: :doubtful, reason: reason}

      case Net.write(socket, :claim_dispute, &Dispute.run/3, cmd) do
        {:ok, _} ->
          {:noreply,
           socket
           |> reload()
           |> assign(info: gettext("Dispute registered."), error: nil, disputing: false)}

        {:error, error} ->
          {:noreply, assign(socket, error: Net.message(error), info: nil)}
      end
    end
  end

  def handle_event("follow", _params, socket) do
    case Net.write(socket, :claim_subscribe, &Subscribe.run/3, %{
           target: %{claim: socket.assigns.claim.id}
         }) do
      {:ok, %{subscription_id: id}} -> {:noreply, assign(socket, followed: id, error: nil)}
      {:error, error} -> {:noreply, assign(socket, error: Net.message(error))}
    end
  end

  def handle_event("unfollow", _params, %{assigns: %{followed: id}} = socket)
      when is_binary(id) do
    case Net.write(socket, :claim_subscribe, &Subscribe.run/3, %{cancel: id}) do
      {:ok, _} -> {:noreply, assign(socket, followed: nil, error: nil)}
      {:error, error} -> {:noreply, assign(socket, error: Net.message(error))}
    end
  end

  # What archiving would do, as `decide` simulates it (DE10): the claims it would report and their areas.
  # Nothing is written.
  def handle_event("simulate", _params, socket) do
    cmd = %{action: :archive, ids: [socket.assigns.claim.id], dry_run: true}

    case Net.write(socket, :claim_decide, &Decide.run/3, cmd) do
      {:ok, %{results: [%{ok: true, by_area: by_area}]}} ->
        figures = %{claims: Enum.sum_by(by_area, & &1.claims), areas: length(by_area)}
        {:noreply, assign(socket, simulation: figures, error: nil)}

      {:ok, %{results: [%{error: error}]}} ->
        {:noreply, assign(socket, simulation: nil, error: Net.message(error), info: nil)}

      {:error, error} ->
        {:noreply, assign(socket, simulation: nil, error: Net.message(error), info: nil)}
    end
  end

  def handle_event("renew", _params, socket),
    do: decide(socket, %{action: :renew}, gettext("Claim renewed."))

  def handle_event("archive", %{"archive" => %{"reason" => reason}}, socket) do
    reason = String.trim(reason)

    if reason == "",
      do: {:noreply, assign(socket, error: gettext("Write the reason."), info: nil)},
      else: decide(socket, %{action: :archive, reason: reason}, gettext("Claim archived."))
  end

  def handle_event("undo", %{"undo" => %{"reason" => reason}}, socket) do
    reason = String.trim(reason)

    if reason == "",
      do: {:noreply, assign(socket, error: gettext("Write the reason."), info: nil)},
      else: decide(socket, %{action: :undo, reason: reason}, gettext("Decision undone."))
  end

  defp decide(socket, cmd, done) do
    cmd = Map.put(cmd, :ids, [socket.assigns.claim.id])

    case Net.write(socket, :claim_decide, &Decide.run/3, cmd) do
      {:ok, %{results: [%{ok: true}]}} ->
        {:noreply, socket |> reload() |> assign(info: done, error: nil)}

      # it may have changed under the page: show it as it is now
      {:ok, %{results: [%{error: error}]}} ->
        {:noreply, socket |> reload() |> assign(error: refusal(cmd, error), info: nil)}

      {:error, error} ->
        {:noreply, assign(socket, error: Net.message(error), info: nil)}
    end
  end

  # why an undo was refused is said in the words of its code
  defp refusal(%{action: :undo}, %{code: code, message: message}),
    do: Net.message(DomainError.new(code, message))

  defp refusal(_cmd, error), do: Net.message(error)

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.net flash={@flash} active={:claims} {net_assigns(assigns)}>
      <.link navigate={"/n/#{@network}/explore"}>← {gettext("Explore")}</.link>
      <Cajetin.notice :if={@info} kind={:ok}>✓ {@info}</Cajetin.notice>
      <Cajetin.notice :if={@error} kind={:error}>! {@error}</Cajetin.notice>

      <Cajetin.claim_block claim={claim(@claim)} reason={ClaimReason.of(@claim)} heading>
        <:banner :if={@claim.pending != []}>
          <div id="pending" class="cj-banner">
            <p :for={p <- @claim.pending}>
              ○ {pending_text(p)}
              <.link :if={@owns and !@read_only} navigate={decide_href(@network, p.text)}>
                {gettext("Decide →")}
              </.link>
            </p>
          </div>
        </:banner>
        <:actions>
          <Cajetin.button
            :if={!@read_only and !@followed}
            id="follow"
            phx-click="follow"
          >
            {gettext("Follow")}
          </Cajetin.button>
          <span :if={@followed}>
            <strong>{gettext("Following ✓")}</strong>
            <button id="unfollow" class="cj-btn cj-btn-quiet" phx-click="unfollow">
              {gettext("Unfollow")}
            </button>
          </span>
          <button
            :if={!@read_only}
            id="toggle-dispute"
            class="cj-btn cj-btn-quiet"
            phx-click="toggle_dispute"
            aria-expanded={to_string(@disputing)}
          >
            {gettext("Dispute")}
          </button>
          <.link navigate={"/n/#{@network}/contribute?about=#{@claim.id}"}>{gettext(
            "Propose a change"
          )}</.link>
        </:actions>
      </Cajetin.claim_block>

      <.form
        :if={@disputing and !@read_only}
        for={%{}}
        as={:dispute}
        id="dispute-form"
        phx-submit="dispute"
        class="cj-card cj-pad cj-stack"
      >
        <Cajetin.field
          id="dispute_reason"
          name="dispute[reason]"
          label={gettext("Why it is no longer true")}
          type="textarea"
          rows="3"
        />
        <div class="cj-actions">
          <Cajetin.button type="submit">
            {gettext("Send to %{owner}", owner: Layouts.role_label([@claim.owner]))}
          </Cajetin.button>
          <span :if={@claim.escalation_days} class="cj-small">
            {ngettext(
              "If it does not decide, it is escalated in %{count} day.",
              "If it does not decide, it is escalated in %{count} days.",
              @claim.escalation_days
            )}
          </span>
        </div>
      </.form>

      <.form
        :if={@undo && !@read_only}
        for={%{}}
        as={:undo}
        id="undo-form"
        phx-submit="undo"
        class="cj-card cj-pad cj-stack"
      >
        <p>{undo_text(@undo, @names)}</p>
        <Cajetin.field id="undo_reason" name="undo[reason]" label={gettext("Why you undo it")} />
        <div><Cajetin.button type="submit">{gettext("Undo")}</Cajetin.button></div>
      </.form>

      <Citations.section citations={@citations} />

      <div class="cj-columns">
        <.related
          :if={@relies_on.nodes != [] or @relies_on.hidden > 0}
          id="relies-on"
          side="up"
          title={gettext("It relies on")}
          items={@relies_on}
          open={MapSet.member?(@more, "up")}
          network={@network}
        />
        <.related
          :if={@dependents.nodes != [] or @dependents.hidden > 0}
          id="dependents"
          side="down"
          title={
            gettext("Depend on it · %{count}", count: length(@dependents.nodes) + @dependents.hidden)
          }
          items={@dependents}
          open={MapSet.member?(@more, "down")}
          network={@network}
        />
      </div>

      <section id="history" class="cj-card">
        <h2 class="cj-card-title">{gettext("History")}</h2>
        <p :if={@answered > 0} class="cj-card-row">
          {ngettext(
            "It has answered %{count} question this year.",
            "It has answered %{count} questions this year.",
            @answered
          )}
        </p>
        <ol class="cj-plain">
          <li :for={line <- @lines} class="cj-card-row">
            <span class="cj-when">{Format.date(line.at)}</span>
            <span><strong>{line.who}</strong> · {line.text}</span>
          </li>
        </ol>
      </section>

      <section class="cj-card cj-pad cj-actions">
        <button id="open-source" class="cj-btn cj-btn-quiet" phx-click="open_source">
          {gettext("Open the saved original")}
        </button>
        <button
          :if={@owns and !@read_only}
          id="simulate"
          class="cj-btn cj-btn-quiet"
          phx-click="simulate"
        >
          {gettext("See what would happen if it is archived")}
        </button>
        <button :if={@owns and !@read_only} id="renew" class="cj-btn cj-btn-quiet" phx-click="renew">
          {gettext("Renew")}
        </button>
      </section>

      <Cajetin.notice :if={@simulation} kind={:warn}>
        <span id="simulation">
          {gettext("If you archive it, %{claims} claims would become suspect in %{areas} areas",
            claims: @simulation.claims,
            areas: @simulation.areas
          )}. {gettext("There may be other claims affected that you cannot see.")} {gettext(
            "This is only a simulation: nothing has been changed."
          )}
        </span>
      </Cajetin.notice>

      <section :if={@source} id="source" class="cj-card cj-pad">
        <h2 class="font-bold">{gettext("Original")}</h2>
        <p class="cj-label">{@source.location}</p>
        <p :if={@source[:content]} style="white-space: pre-wrap">{@source.content}</p>
        <p :if={@source[:copy] && !@source[:content]}>
          {gettext("The original is not a text file: download it from custody.")}
          <.link
            :if={@source[:document_id]}
            navigate={"/n/#{@network}/documents/#{@source.document_id}"}
          >{gettext("Open the document →")}</.link>
        </p>
        <p :if={!@source[:copy]}>
          {gettext("There is no saved copy; the source is at the location shown.")}
        </p>
      </section>

      <.aliases :if={@claim.kind == :claim} claim={@claim} />

      <.form
        :if={@owns and !@read_only}
        for={%{}}
        as={:archive}
        id="archive-form"
        phx-submit="archive"
        class="cj-card cj-pad cj-stack"
      >
        <Cajetin.field
          id="archive_reason"
          name="archive[reason]"
          label={gettext("Archive this claim (reason)")}
        />
        <div><Cajetin.button type="submit" danger>{gettext("Archive")}</Cajetin.button></div>
      </.form>
    </Layouts.net>
    """
  end

  attr :id, :string, required: true
  attr :side, :string, required: true
  attr :title, :string, required: true
  attr :items, :map, required: true
  attr :open, :boolean, required: true
  attr :network, :string, required: true

  defp related(assigns) do
    assigns =
      assign(assigns,
        shown:
          if(assigns.open, do: assigns.items.nodes, else: Enum.take(assigns.items.nodes, @shown)),
        rest: if(assigns.open, do: 0, else: max(length(assigns.items.nodes) - @shown, 0))
      )

    ~H"""
    <section id={@id} class="cj-card">
      <h2 class="cj-card-title">{@title}</h2>
      <p :for={n <- @shown} class="cj-card-row">
        <Cajetin.state_mark :if={n[:claim]} state={n.claim.state} />
        <.link :if={n[:claim]} navigate={"/n/#{@network}/claims/#{n.id}"}>{n.claim.text}</.link>
        <span :if={!n[:claim]}>{n.id}</span>
      </p>
      <p :if={@rest > 0} class="cj-card-row">
        <button
          type="button"
          id={"more-#{@side}"}
          class="cj-btn cj-btn-quiet"
          phx-click="more"
          phx-value-side={@side}
        >
          {gettext("%{count} more →", count: @rest)}
        </button>
      </p>
      <p :if={@items.hidden > 0} class="cj-card-row cj-small">
        {gettext("And %{count} that you cannot see.", count: @items.hidden)}
      </p>
    </section>
    """
  end

  attr :claim, :map, required: true

  defp aliases(assigns) do
    ~H"""
    <section id="aliases" class="cj-card cj-pad">
      <h2 class="font-bold">{gettext("How this claim is found")}</h2>
      <p :if={is_nil(@claim.alias_index)} class="cj-label">
        {gettext("Only by its own text. The sweep of phrasings has not processed it yet.")}
      </p>
      <p :if={@claim.alias_index && !@claim.alias_index.current} class="cj-label">
        {gettext(
          "Indexed for version %{indexed}; version %{version} will be indexed in the next sweep.",
          indexed: @claim.alias_index.version,
          version: @claim.version
        )}
      </p>
      <p
        :if={@claim.alias_index && @claim.alias_index.current && @claim.alias_index.questions == []}
        class="cj-label"
      >
        {gettext(
          "Processed without phrasings of its own: it is found by its text and by the words of its source."
        )}
      </p>
      <ul :if={@claim.alias_index && @claim.alias_index.questions != []}>
        <li :for={q <- @claim.alias_index.questions} class="cj-label">
          {gettext("“%{question}”", question: q)}
        </li>
      </ul>
      <p :if={@claim.alias_index && @claim.alias_index.questions != []} class="cj-hint">
        {gettext("The network also finds it with these questions, on version %{version}.",
          version: @claim.alias_index.version
        )}
      </p>
    </section>
    """
  end

  defp undo_text(%{kind: :archive} = undo, names),
    do:
      gettext("%{name} archived it on %{date}. It can be undone until %{until}.",
        name: Map.get(names, undo.by, undo.by),
        date: Format.date(undo.at),
        until: Format.datetime(undo.until)
      )

  defp undo_text(%{kind: :rejection} = undo, names),
    do:
      gettext("%{name} rejected it on %{date}. It can be undone until %{until}.",
        name: Map.get(names, undo.by, undo.by),
        date: Format.date(undo.at),
        until: Format.datetime(undo.until)
      )

  defp pending_text(%{kind: :move, text: text}),
    do: gettext("There is a proposed move: “%{text}”", text: text)

  defp pending_text(%{text: text}),
    do: gettext("There is a proposed change: “%{text}”", text: text)

  defp decide_href(network, text), do: "/n/#{network}/decide?" <> URI.encode_query(q: text)

  defp claim(c) do
    %{
      id: c.id,
      text: c.text,
      state: c.state,
      owner: "#{Layouts.role_label([c.owner])} · #{c.area}",
      source: c.source.location,
      valid_until: c.valid_until && Format.date(c.valid_until)
    }
  end
end
