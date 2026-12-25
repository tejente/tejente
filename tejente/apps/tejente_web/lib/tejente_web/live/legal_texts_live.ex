defmodule TejenteWeb.LegalTextsLive do
  @moduledoc """
  The legal texts of the instance (LT3-LT6, LT9), for who holds `accounts.legal_texts.manage`: the operator, the
  terms and the privacy policy in English and Spanish, their preview, «Publish» and the history. The use cases
  check the permission again, with the actor as it is at that moment.

  The number the writing started from travels in the form, so that a page that reconnects keeps it (LT5).
  """
  use TejenteWeb, :live_view

  alias Tejente.Accounts.LegalTexts.Application.{
    CountAcceptances,
    ListPublications,
    PublishLegalTexts,
    ReadPublication
  }

  alias Tejente.Accounts.Users.Application.FindEmails
  alias Tejente.Shared.Actor
  alias TejenteWeb.{Auth, Cajetin, Format, Legal, LegalHTML}

  @fields ~w(operator_name operator_contact terms_en terms_es privacy_en privacy_es)

  @impl true
  def mount(_params, session, socket) do
    publication = Legal.current()

    socket =
      assign(socket,
        page_title: gettext("Legal texts"),
        actor: Auth.actor_reader(session),
        based_on: if(publication, do: publication.number, else: 0),
        form: fields_of(publication),
        problems: %{},
        info: nil,
        error: nil,
        preview: false,
        reading: nil
      )

    {:ok, socket |> history() |> totals()}
  end

  # what is in force, or the default
  defp fields_of(nil) do
    Map.merge(Map.new(@fields, &{&1, ""}), %{
      "terms_en" => Legal.default_text(:terms),
      "privacy_en" => Legal.default_text(:privacy)
    })
  end

  defp fields_of(publication),
    do: Map.new(@fields, &{&1, Map.fetch!(publication, String.to_existing_atom(&1)) || ""})

  defp history(socket) do
    case ListPublications.run(%{actor: socket.assigns.actor.()}) do
      {:ok, publications} ->
        {:ok, emails} =
          FindEmails.run(%{
            actor: Actor.system(),
            user_ids: publications |> Enum.map(& &1.published_by) |> Enum.uniq()
          })

        assign(socket, publications: publications, emails: emails)

      {:error, _} ->
        assign(socket, publications: [], emails: %{})
    end
  end

  # LT18: numbers only
  defp totals(socket) do
    case CountAcceptances.run(%{actor: socket.assigns.actor.()}) do
      {:ok, totals} -> assign(socket, totals: totals)
      {:error, _} -> assign(socket, totals: nil)
    end
  end

  @impl true
  def handle_event("change", %{"legal" => typed}, socket),
    do: {:noreply, typed(socket, typed)}

  def handle_event("publish", %{"legal" => typed}, socket),
    do: {:noreply, socket |> typed(typed) |> publish()}

  def handle_event("preview", _params, socket),
    do: {:noreply, assign(socket, preview: !socket.assigns.preview)}

  # only the fields: nothing is published. There is no default in Spanish, so those are emptied: left as they
  # were, readers in Spanish would go on seeing them
  def handle_event("default", _params, socket) do
    form =
      Map.merge(socket.assigns.form, %{
        "terms_en" => Legal.default_text(:terms),
        "terms_es" => "",
        "privacy_en" => Legal.default_text(:privacy),
        "privacy_es" => ""
      })

    {:noreply, assign(socket, form: form, info: nil, error: nil, problems: %{})}
  end

  def handle_event("read", %{"number" => number}, socket) do
    with {number, ""} <- Integer.parse(number),
         {:ok, publication} <-
           ReadPublication.run(%{actor: socket.assigns.actor.(), number: number}) do
      {:noreply, assign(socket, reading: publication)}
    else
      _ -> {:noreply, assign(socket, reading: nil)}
    end
  end

  defp typed(socket, typed) do
    form =
      for {field, value} <- Map.take(typed, @fields),
          is_binary(value),
          reduce: socket.assigns.form do
        form -> Map.put(form, field, value)
      end

    based_on =
      case Integer.parse(to_string(typed["based_on"])) do
        {number, ""} -> number
        _ -> socket.assigns.based_on
      end

    assign(socket, form: form, based_on: based_on)
  end

  defp publish(socket) do
    input =
      @fields
      |> Map.new(&{String.to_existing_atom(&1), socket.assigns.form[&1]})
      |> Map.merge(%{actor: socket.assigns.actor.(), based_on: socket.assigns.based_on})

    socket = assign(socket, info: nil, error: nil, problems: %{})

    case PublishLegalTexts.run(input) do
      {:ok, {:published, publication}} ->
        socket
        |> published(publication)
        |> assign(
          info: gettext("Publication %{number} is published.", number: publication.number)
        )

      {:ok, {:unchanged, publication}} ->
        socket
        |> published(publication)
        |> assign(
          info:
            gettext(
              "Nothing changed: publication %{number} already says this, so no new one was made.",
              number: publication.number
            )
        )

      # told once: what they typed stays, and publishing again goes over the one they were told of
      {:error, {:stale, number}} ->
        socket
        |> history()
        |> totals()
        |> assign(
          based_on: number,
          error:
            gettext(
              "Somebody else published publication %{number} while you were writing. Nothing was published and your text is kept. Read theirs in the history; publishing again replaces it.",
              number: number
            )
        )

      {:error, {:invalid_fields, problems}} ->
        assign(socket,
          problems: Map.new(problems, fn {field, problem} -> {to_string(field), problem} end),
          error: gettext("Nothing was published. Check the marked fields.")
        )

      {:error, {:forbidden, _}} ->
        assign(socket, error: gettext("You are not allowed to access this page."))
    end
  end

  defp published(socket, publication) do
    socket
    |> assign(based_on: publication.number, form: fields_of(publication))
    |> history()
    |> totals()
  end

  defp problem(problems, field) do
    case problems[field] do
      nil ->
        nil

      :required ->
        gettext("It is required.")

      {:too_long, max} ->
        gettext("It is longer than %{max} characters.", max: Format.number(max))

      :format when field == "operator_contact" ->
        gettext("It is an e-mail or an address that starts with https://.")

      :format ->
        gettext("It has characters that cannot be kept.")
    end
  end

  defp label("operator_name"), do: gettext("Name of the operator")
  defp label("operator_contact"), do: gettext("Contact of the operator (e-mail or https://)")
  defp label("terms_en"), do: gettext("Terms of use (English)")
  defp label("terms_es"), do: gettext("Terms of use (Spanish, optional)")
  defp label("privacy_en"), do: gettext("Privacy policy (English)")
  defp label("privacy_es"), do: gettext("Privacy policy (Spanish, optional)")

  # the texts of `source` that there are, rendered with its operator
  defp documents(source, operator) do
    {name, contact} = operator

    for field <- ~w(terms_en terms_es privacy_en privacy_es),
        text = source[field],
        is_binary(text) and String.trim(text) != "" do
      {field, Legal.blocks(text, name, contact)}
    end
  end

  defp typed_operator(form) do
    {name, contact} = Legal.operator(nil)
    {present(form["operator_name"], name), present(form["operator_contact"], contact)}
  end

  defp present(value, default) do
    case String.trim(value) do
      "" -> default
      text -> text
    end
  end

  attr :id, :string, required: true
  attr :documents, :list, required: true

  defp rendered(assigns) do
    ~H"""
    <div id={@id} class="cj-stack">
      <section :for={{field, blocks} <- @documents} class="cj-card cj-pad cj-stack">
        <p class="cj-label">{label(field)}</p>
        <LegalHTML.document blocks={blocks} />
      </section>
    </div>
    """
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.instance flash={@flash} active={:settings} {header_assigns(assigns)}>
      <p class="cj-label">
        <.link id="back" navigate={~p"/admin/settings"}>{gettext("← Settings")}</.link>
      </p>
      <Cajetin.page_header
        title={gettext("Legal texts")}
        intro={
          gettext(
            "The terms of use and the privacy policy of this instance. Every publication is kept; the last one is in force."
          )
        }
      />
      <Cajetin.notice :if={@publications == []} id="legal-unpublished">
        ○ {gettext("Nothing is published yet: the public pages show the default text of Tejente.")}
      </Cajetin.notice>
      <Cajetin.notice :if={@info} id="legal-info" kind={:ok}>✓ {@info}</Cajetin.notice>
      <Cajetin.notice :if={@error} id="legal-error" kind={:error}>! {@error}</Cajetin.notice>

      <section :if={@totals} id="legal-totals" class="cj-card cj-pad cj-stack">
        <h2 class="font-bold">
          {gettext("Acceptances of publication %{number}", number: @totals.number)}
        </h2>
        <dl class="cj-build-info">
          <div class="cj-cell">
            <dt class="cj-label">{gettext("Accounts that accepted it")}</dt>
            <dd id="legal-accepted-count" class="font-bold">{Format.number(@totals.accepted)}</dd>
          </div>
          <div class="cj-cell">
            <dt class="cj-label">{gettext("Accounts that have not")}</dt>
            <dd id="legal-pending-count" class="font-bold">{Format.number(@totals.pending)}</dd>
          </div>
        </dl>
        <p class="cj-hint cj-muted">
          {gettext(
            "The accounts of the instance are not counted: nobody asks them. No names or e-mails are shown."
          )}
        </p>
      </section>

      <form id="legal-form" phx-change="change" phx-submit="publish">
        <section class="cj-card cj-pad cj-stack">
          <input type="hidden" id="legal_based_on" name="legal[based_on]" value={@based_on} />
          <Cajetin.field
            :for={field <- ~w(operator_name operator_contact)}
            id={"legal_" <> field}
            name={"legal[#{field}]"}
            label={label(field)}
            value={@form[field]}
            error={problem(@problems, field)}
            phx-debounce="blur"
          />
          <p id="legal-placeholders" class="cj-hint cj-muted">
            {gettext(
              "In a text, %{operator} and %{contact} are replaced with these two. A text takes headings, lists, bold and links. %{contact} does not work on its own as the address of a link: it is shown as text.",
              operator: "{{operator}}",
              contact: "{{contact}}"
            )}
          </p>
          <Cajetin.field
            :for={field <- ~w(terms_en terms_es privacy_en privacy_es)}
            id={"legal_" <> field}
            name={"legal[#{field}]"}
            type="textarea"
            label={label(field)}
            value={@form[field]}
            error={problem(@problems, field)}
            rows="14"
            phx-debounce="blur"
          />
          <p class="cj-hint cj-muted">
            {gettext(
              "Without a Spanish text, readers in Spanish see the English one. «Put the default text back» fills the English fields and empties the Spanish ones."
            )}
          </p>
          <div class="cj-actions">
            <Cajetin.button type="submit" id="publish">{gettext("Publish")}</Cajetin.button>
            <Cajetin.button type="button" id="show-preview" quiet phx-click="preview">
              {if @preview, do: gettext("Hide the preview"), else: gettext("Preview")}
            </Cajetin.button>
            <Cajetin.button type="button" id="use-default" quiet phx-click="default">
              {gettext("Put the default text back")}
            </Cajetin.button>
          </div>
        </section>
      </form>

      <.rendered :if={@preview} id="preview" documents={documents(@form, typed_operator(@form))} />

      <section
        :if={@publications != []}
        class="cj-card cj-pad cj-stack"
        aria-labelledby="history-title"
      >
        <h2 id="history-title" class="font-bold">{gettext("History")}</h2>
        <ul class="cj-stack">
          <li :for={publication <- @publications} id={"publication-#{publication.number}"}>
            {gettext("Publication %{number} · %{date} · %{author}",
              number: publication.number,
              date: Format.datetime(publication.published_at),
              author: @emails[publication.published_by] || publication.published_by
            )}
            <Cajetin.button type="button" quiet phx-click="read" phx-value-number={publication.number}>
              {gettext("Read")}
            </Cajetin.button>
          </li>
        </ul>
      </section>

      <section :if={@reading} id="reading" class="cj-stack">
        <h2 class="font-bold">
          {gettext("Publication %{number}", number: @reading.number)}
        </h2>
        <p>{@reading.operator_name} · {@reading.operator_contact}</p>
        <.rendered
          id="reading-texts"
          documents={documents(fields_of(@reading), Legal.operator(@reading))}
        />
      </section>
    </Layouts.instance>
    """
  end
end
