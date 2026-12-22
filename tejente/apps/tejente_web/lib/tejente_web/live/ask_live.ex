defmodule TejenteWeb.AskLive do
  @moduledoc """
  Explorar (WB7, VF2, mock-up Explorar): one question; in tabs, the claims that answer it, the documents
  whose text or title come close and the work about it; or "the network does not know this yet" with a
  button that registers the gap. The question lives in the address, and only asking it in the box
  counts as usage: opening that address again or reconnecting does not. Nothing is decided here:
  `search`, `report_gap` and `explore` answer.
  """
  use TejenteWeb, :live_view

  alias Tejente.Knowledge.Gaps.Application.ReportGap
  alias Tejente.Knowledge.Search.Application.{Explore, GetClaim, Search}
  alias TejenteWeb.{Cajetin, ClaimReason, Format, Net, WorkView}

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(
       page_title: gettext("Explore"),
       question: "",
       asking: nil,
       answer: nil,
       gap: nil,
       gap_request: nil,
       error: nil,
       tab: "claims",
       skills?: Net.can?(socket, :skill_read),
       entities?: Net.can?(socket, :entity_read),
       pointers?: Net.can?(socket, :pointer_read)
     )
     |> assign(:popular, popular(socket))}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    question = String.trim(params["q"] || "")
    tab = if params["tab"] in ~w(claims documents works), do: params["tab"], else: "claims"
    socket = assign(socket, tab: tab)

    cond do
      question == "" ->
        {:noreply, assign(socket, question: "", answer: nil, gap: nil)}

      question == socket.assigns.question and socket.assigns.answer ->
        {:noreply, socket}

      # The first, static, render does not search: the connected one does.
      connected?(socket) ->
        {:noreply, search(socket, question)}

      true ->
        {:noreply, assign(socket, question: question)}
    end
  end

  defp search(socket, question) do
    opts = %{record: socket.assigns.asking == question, related: true}
    ask = fn d, actor, cmd -> Search.run(d, actor, cmd, opts) end
    socket = assign(socket, question: question, asking: nil, gap: nil)

    case Net.run(socket, :claim_read, ask, %{question: question, limit: 3}) do
      {:ok, answer} ->
        results = Enum.map(answer.results, &with_reason(socket, &1))

        assign(socket,
          answer: %{answer | results: results},
          error: nil,
          gap_request: Net.request_id()
        )

      {:error, error} ->
        assign(socket, answer: nil, error: Net.message(error))
    end
  end

  # A claim that is not plainly active says why, in the language of the person.
  defp with_reason(_socket, %{state: :active} = result), do: Map.put(result, :reason, nil)

  defp with_reason(socket, result) do
    reason =
      case Net.run(socket, :claim_read, &GetClaim.run/3, %{id: result.id}) do
        {:ok, claim} -> ClaimReason.of(claim)
        _ -> nil
      end

    Map.put(result, :reason, reason)
  end

  @impl true
  def handle_event("ask", %{"ask" => %{"question" => question}}, socket) do
    case String.trim(question) do
      "" ->
        {:noreply,
         socket
         |> assign(answer: nil, question: "", gap: nil, error: gettext("Write a question."))}

      question ->
        {:noreply,
         socket
         |> assign(asking: question, answer: nil, error: nil)
         |> push_patch(to: address(socket.assigns.network, question, "claims"))}
    end
  end

  def handle_event("pick", %{"question" => question}, socket),
    do: handle_event("ask", %{"ask" => %{"question" => question}}, socket)

  # The request id belongs to the question shown, so a second click is the same request.
  def handle_event(
        "report_gap",
        _params,
        %{assigns: %{answer: %{}, gap_request: request}} = socket
      ) do
    cmd = %{request_id: request, question: socket.assigns.question}

    case Net.run(socket, :gap_report, &ReportGap.run/3, cmd) do
      {:ok, %{count: count}} -> {:noreply, assign(socket, gap: count)}
      {:error, error} -> {:noreply, assign(socket, error: Net.message(error))}
    end
  end

  def handle_event("report_gap", _params, socket), do: {:noreply, socket}

  @impl true
  def handle_info({:network_changed, _}, socket),
    do: {:noreply, assign(socket, :popular, popular(socket))}

  def handle_info(_message, socket), do: {:noreply, socket}

  defp popular(socket) do
    case Net.run(socket, :claim_explore, &Explore.run/3, %{mode: :popular, limit: 4}) do
      {:ok, %{items: items}} -> Enum.map(items, & &1.question)
      _ -> []
    end
  end

  defp address(network, question, tab) do
    query = if tab == "claims", do: [q: question], else: [q: question, tab: tab]
    "/n/#{network}/explore?" <> URI.encode_query(query)
  end

  defp found(answer, "claims"), do: length(answer.results)
  defp found(answer, "documents"), do: length(answer.related.documents)
  defp found(answer, "works"), do: length(answer.related.works)

  defp tabs,
    do: [
      {"claims", gettext("Claims")},
      {"documents", gettext("Documents")},
      {"works", gettext("Work")}
    ]

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.net flash={@flash} active={:explore} {net_assigns(assigns)}>
      <Cajetin.page_header
        title={gettext("Explore")}
        intro={
          gettext(
            "Ask in your own words. The network answers with claims that have an owner, a source and an expiry, or tells you it does not know yet."
          )
        }
      />

      <.form for={%{}} as={:ask} id="ask-form" phx-submit="ask" class="cj-search">
        <label class="cj-sr-only" for="ask_question">{gettext("Question")}</label>
        <input
          id="ask_question"
          name="ask[question]"
          value={@question}
          autocomplete="off"
          placeholder={gettext("Search what the network knows")}
        />
        <button type="submit">{gettext("Search")}</button>
      </.form>
      <Cajetin.notice :if={@error} kind={:error}>! {@error}</Cajetin.notice>

      <section :if={@answer} id="answer" class="cj-stack">
        <div class="cj-tabs" role="tablist" aria-label={gettext("What to look for")}>
          <.link
            :for={{key, label} <- tabs()}
            id={"tab-" <> key}
            class="cj-tab"
            role="tab"
            aria-selected={to_string(@tab == key)}
            patch={address(@network, @question, key)}
          >
            {label} · {found(@answer, key)}
          </.link>
        </div>

        <div :if={@tab == "claims"} class="cj-stack">
          <Cajetin.claim_block
            :for={r <- @answer.results}
            claim={claim(r)}
            reason={r.reason}
            href={"/n/#{@network}/claims/#{r.id}"}
          >
            <:actions>
              <.link navigate={"/n/#{@network}/claims/#{r.id}"}>{gettext("Open claim →")}</.link>
            </:actions>
          </Cajetin.claim_block>

          <Cajetin.empty :if={not @answer.answered}>
            <p class="font-bold" style="color: var(--cj-ink)">
              {gettext("The network does not know this yet.")}
            </p>
            <p :if={@answer.results != []}>
              {gettext("What is above is close, but does not fully answer it.")}
            </p>
            <div style="margin-top: 16px">
              <.gap gap={@gap} read_only={@read_only} />
            </div>
          </Cajetin.empty>

          <div :if={@answer.answered} class="cj-actions">
            <span class="cj-small">{gettext("Not what you were looking for?")}</span>
            <.gap gap={@gap} read_only={@read_only} quiet />
          </div>
        </div>

        <div :if={@tab == "documents"} class="cj-card">
          <p :if={@answer.related.documents == []} class="cj-card-row">
            {gettext("No document comes close to that question.")}
          </p>
          <p :for={d <- @answer.related.documents} class="cj-card-row">
            <.link navigate={"/n/#{@network}/documents/#{d.id}"}><strong>{d.title}</strong></.link>
            <span class="cj-label">{d.area}</span>
          </p>
        </div>

        <div :if={@tab == "works"} class="cj-card">
          <p :if={@answer.related.works == []} class="cj-card-row">
            {gettext("There is no open work about that.")}
          </p>
          <p :for={w <- @answer.related.works} class="cj-card-row">
            <WorkView.state_mark state={w.state} />
            <.link navigate={"/n/#{@network}/work/#{w.id}"}><strong>{w.title}</strong></.link>
            <span class="cj-label">{w.area}</span>
          </p>
        </div>
      </section>

      <p>
        <.link navigate={~p"/n/#{@network}/claims"}>{gettext("See all claims, with filters →")}</.link>
      </p>

      <section :if={!@answer and @popular != []} class="cj-card">
        <div class="cj-pad">
          <h2 class="font-bold">{gettext("Also asked")}</h2>
          <ul style="margin-top: 8px">
            <li :for={q <- @popular}>
              <button
                type="button"
                class="cj-chip-btn"
                phx-click="pick"
                phx-value-question={q}
              >{q}</button>
            </li>
          </ul>
        </div>
      </section>
      <nav id="also" class="cj-also" aria-label={gettext("Also in this network")}>
        <span class="cj-label">{gettext("Also in this network")}</span>
        <.link id="also-secrets" navigate={~p"/n/#{@network}/secrets"}>{gettext("Secrets")}</.link>
        <.link navigate={~p"/n/#{@network}/documents"}>{gettext("Documents (%{count})",
          count: @documents_count
        )}</.link>
        <.link :if={@work_count} navigate={~p"/n/#{@network}/work"}>{gettext("Work (%{count})",
          count: @work_count
        )}</.link>
        <.link :if={@work_count} id="also-cases" navigate={~p"/n/#{@network}/cases"}>
          {gettext("Cases")}
        </.link>
        <.link :if={@skills?} navigate={~p"/n/#{@network}/skills"}>Skills</.link>
        <.link :if={@entities?} id="also-entities" navigate={~p"/n/#{@network}/entities"}>
          {gettext("Entities")}
        </.link>
        <.link :if={@pointers?} id="also-pointers" navigate={~p"/n/#{@network}/pointers"}>
          {gettext("Pointers")}
        </.link>
      </nav>
    </Layouts.net>
    """
  end

  attr :gap, :integer, default: nil
  attr :read_only, :boolean, required: true
  attr :quiet, :boolean, default: false

  defp gap(assigns) do
    ~H"""
    <p :if={@gap} id="gap-done" class="cj-notice cj-active">{gap_text(@gap)}</p>
    <Cajetin.button
      :if={!@gap}
      id="report-gap"
      quiet={@quiet}
      phx-click="report_gap"
      disabled={@read_only}
    >
      {gettext("Let the owner know")}
    </Cajetin.button>
    """
  end

  defp gap_text(n) do
    "✓ " <>
      ngettext(
        "Gap registered: %{count} person has asked it.",
        "Gap registered: %{count} people have asked it.",
        n
      )
  end

  defp claim(r) do
    %{
      id: r.id,
      text: r.text,
      state: r.state,
      owner: Layouts.role_label([r.owner]),
      source: r.source.location,
      valid_until: r.valid_until && Format.date(r.valid_until)
    }
  end
end
