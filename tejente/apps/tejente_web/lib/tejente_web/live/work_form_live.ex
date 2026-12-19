defmodule TejenteWeb.WorkFormLive do
  @moduledoc """
  Edit a work (request 17, WK14, mock-up «Editar»). Creating is done on the list page (FT3), so
  `/work/new` leads there. The form only collects: the use cases decide, and their refusals (forbidden
  data of the area) are shown beside the field they are about, never lost.
  """
  use TejenteWeb, :live_view

  alias Tejente.Knowledge.Work.Application.{Get, Update}
  alias TejenteWeb.{Cajetin, Net, WorkView}

  @impl true
  def mount(%{"network" => network} = params, _session, socket) do
    socket = assign(socket, base: "/n/#{network}/work", errors: %{}, error: nil, work: nil)

    cond do
      not Net.can?(socket, :work_write) ->
        {:ok, push_navigate(socket, to: socket.assigns.base)}

      params["id"] ->
        case Net.run(socket, :work_read, &Get.run/3, %{id: params["id"]}) do
          {:ok, work} ->
            {:ok,
             assign(socket, page_title: gettext("Edit work"), work: work, form: from_work(work))}

          {:error, _} ->
            {:ok, push_navigate(socket, to: socket.assigns.base)}
        end

      true ->
        {:ok, push_navigate(socket, to: socket.assigns.base <> "?nuevo=1")}
    end
  end

  defp from_work(w),
    do: %{
      "title" => w.title,
      "description" => w.description || "",
      "acceptance" => w.acceptance || "",
      "priority" => to_string(w.priority),
      "due" => WorkView.due_input(w.due_at) || ""
    }

  @impl true
  def handle_event("change", %{"w" => form}, socket), do: {:noreply, assign(socket, form: form)}

  def handle_event("save", %{"w" => form}, socket) do
    socket = assign(socket, form: form, errors: %{}, error: nil)

    case due(form["due"]) do
      {:ok, due} -> edit(socket, form, due)
      {:error, field, text} -> {:noreply, assign(socket, errors: %{field => text})}
    end
  end

  defp edit(socket, form, due) do
    cmd =
      %{
        id: socket.assigns.work.id,
        title: String.trim(form["title"]),
        description: form["description"],
        acceptance: form["acceptance"],
        priority: String.to_existing_atom(form["priority"])
      }
      |> Map.merge(if due, do: %{due_at: due}, else: %{clear_due: true})

    case Net.write(socket, :work_write, &Update.run/3, cmd) do
      {:ok, _} -> {:noreply, push_navigate(socket, to: "#{socket.assigns.base}/#{cmd.id}")}
      {:error, error} -> {:noreply, fail(socket, error)}
    end
  end

  defp fail(socket, %{code: :forbidden_data} = error),
    do: assign(socket, errors: %{"description" => error.message || Net.message(error)})

  defp fail(socket, error), do: assign(socket, error: error.message || Net.message(error))

  defp due(value) do
    case WorkView.parse_due(value) do
      :error -> {:error, "due", gettext("The date is not valid.")}
      at -> {:ok, at}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.net flash={@flash} active={:explore} {net_assigns(assigns)}>
      <div class="cj-row">
        <.link navigate={"#{@base}/#{@work.id}"}>← {gettext("Back")}</.link>
      </div>
      <Cajetin.page_header title={gettext("Edit work")} />
      <Cajetin.notice :if={@read_only} kind={:warn}>
        {gettext("The network is suspended: it cannot be saved.")}
      </Cajetin.notice>
      <Cajetin.notice :if={@error} kind={:error}>{@error}</Cajetin.notice>
      <form id="work-form" class="cj-w-form" phx-change="change" phx-submit="save">
        <Cajetin.field
          id="w-title"
          name="w[title]"
          label={gettext("Title")}
          value={@form["title"]}
          required
          maxlength="200"
        />
        <Cajetin.field
          id="w-description"
          name="w[description]"
          type="textarea"
          label={gettext("Description")}
          value={@form["description"]}
          error={@errors["description"]}
        />
        <Cajetin.field
          id="w-acceptance"
          name="w[acceptance]"
          type="textarea"
          label={gettext("Acceptance criterion")}
          value={@form["acceptance"]}
        />
        <div class="cj-field">
          <label for="w-priority">{gettext("Priority")}</label>
          <select id="w-priority" name="w[priority]">
            <option
              :for={p <- ~w(low normal high urgent)a}
              value={p}
              selected={@form["priority"] == to_string(p)}
            >
              {WorkView.priority_label(p)}
            </option>
          </select>
        </div>
        <Cajetin.field
          id="w-due"
          name="w[due]"
          type="date"
          label={gettext("Due (optional)")}
          value={@form["due"]}
          error={@errors["due"]}
        />
        <div class="cj-row">
          <Cajetin.button type="submit" disabled={@read_only}>{gettext("Save")}</Cajetin.button>
          <Cajetin.button quiet navigate={"#{@base}/#{@work.id}"}>
            {gettext("Cancel")}
          </Cajetin.button>
        </div>
      </form>
    </Layouts.net>
    """
  end
end
