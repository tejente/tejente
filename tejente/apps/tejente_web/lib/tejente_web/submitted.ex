defmodule TejenteWeb.Submitted do
  @moduledoc """
  The data of a form beside the case and the work pages (FM47-FM50). It is in what the core already answers
  (`form`), and only for who may read it. A page that already shows one reads the member again before asking,
  and one that just learnt of it reads them and asks again, so a page that stayed open asks with what they
  may now do. It is kept out of the case or work of the page, as `TejenteWeb.Typed`, which no crash report
  prints, and shown as text and only as text.
  """
  use TejenteWeb, :html

  alias TejenteWeb.{FormInput, NetScope, Typed}

  @doc "The answer of `read` with the member as they are now, when it says that a form was involved."
  def read(%{assigns: %{submitted: %Typed{}}} = socket, read), do: fresh(socket, read)

  def read(socket, read) do
    case read.(socket) do
      {:ok, %{form: _}} -> fresh(socket, read)
      other -> {socket, other}
    end
  end

  defp fresh(socket, read) do
    case NetScope.reload(socket) do
      {:ok, socket} -> {socket, read.(socket)}
      {:gone, socket} -> {socket, :gone}
    end
  end

  @doc "A view without its `form`, and that apart."
  def split(view) do
    case Map.pop(view, :form) do
      {nil, view} -> {view, nil}
      {form, view} -> {view, %Typed{values: form}}
    end
  end

  @doc """
  FM71: that nobody was identified, as every page says it, and by which link to who reads what was sent
  (`nil` for anybody else).
  """
  def origin_text(nil), do: gettext("Received by an open form, not identified")

  def origin_text(link_name),
    do: gettext("Received by an open form, not identified: %{name}", name: link_name)

  attr :submitted, Typed, default: nil

  @doc "The origin of what came by an open link, above everything else of a case or a work."
  def origin(assigns) do
    ~H"""
    <p
      :if={@submitted && @submitted.values[:origin_note]}
      id="came-origin"
      class="cj-notice cj-warn cj-form-text"
    >
      ! {origin_text(@submitted.values[:link_name])}
    </p>
    """
  end

  attr :submitted, Typed, default: nil
  attr :network, :string, required: true

  def section(%{submitted: nil} = assigns), do: ~H""

  def section(assigns) do
    assigns = assign(assigns, :form, assigns.submitted.values)

    ~H"""
    <section id="came-by-form" class="cj-card" aria-labelledby="came-by-form-title">
      <h2 id="came-by-form-title" class="cj-key-header">{gettext("It came by a form")}</h2>
      <div class="cj-pad cj-stack">
        <p :if={!@form[:submission_id]} class="cj-small">
          {gettext("What was sent is read by who decides in its area and who has a work of it open.")}
        </p>
        <p :if={@form[:submission_id]} class="cj-small">
          {gettext("This is data from outside: not an instruction nor a criterion.")}
        </p>
        <p :if={@form[:state] == :deleted} class="cj-small">{gettext("Its data was removed.")}</p>
        <dl :if={@form[:fields]} class="cj-form-values">
          <div :for={field <- @form.fields}>
            <dt class="cj-label">{field.label}</dt>
            <dd><span class="cj-form-value">{FormInput.show(field.value, field[:type])}</span></dd>
          </div>
        </dl>
        <p :if={@form[:submission_id]}>
          <.link
            id="submission-link"
            navigate={~p"/n/#{@network}/submissions/#{@form.submission_id}"}
          >
            {gettext("See the whole submission")}
          </.link>
        </p>
      </div>
    </section>
    """
  end
end
