defmodule TejenteWeb.SubmissionLive do
  @moduledoc """
  One submission (FM48), at `/n/:network/submissions/:id`: the fields of the version it came with, for who
  decides in the area and whoever has a work of the case it opened while that work is open. The member is
  read again on every patch and on every change of the network, and what was sent is held as
  `TejenteWeb.Typed` and shown as text and only as text (FM30, FM32).
  """
  use TejenteWeb, :live_view

  alias Tejente.Knowledge.Forms.Application.GetSubmission
  alias TejenteWeb.{Cajetin, Format, FormInput, Net, NetScope, Typed}

  @impl true
  def mount(_params, _session, socket),
    do: {:ok, assign(socket, page_title: gettext("Submission"), id: nil, sent: nil, read?: false)}

  @impl true
  def handle_params(%{"id" => id}, _uri, socket) do
    socket = assign(socket, id: id)

    # the first read of a page follows the one of its `mount`; any later one reads the member again
    if connected?(socket) and socket.assigns.read?,
      do: again(socket),
      else: {:noreply, load(socket)}
  end

  @impl true
  def handle_info({kind, _}, socket) when kind in [:network_changed, :domain_event],
    do: again(socket)

  def handle_info(_message, socket), do: {:noreply, socket}

  @impl true
  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp again(socket) do
    case NetScope.reload(socket) do
      {:ok, socket} -> {:noreply, load(socket)}
      {:gone, socket} -> {:noreply, assign(socket, sent: nil)}
    end
  end

  # nothing of it stays on the page, nor in the socket, once it cannot be read
  defp load(socket) do
    case Net.run(socket, :work_read, &GetSubmission.run/3, %{id: socket.assigns.id}) do
      {:ok, sent} -> assign(socket, sent: unprinted(sent), read?: true)
      {:error, _} -> assign(socket, sent: nil, read?: true)
    end
  end

  defp unprinted(%{data: data} = sent), do: %{sent | data: %Typed{values: data}}
  defp unprinted(sent), do: sent

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.net flash={@flash} active={:forms} {net_assigns(assigns)}>
      <div class="cj-forms">
        <Cajetin.page_header title={gettext("Submission")} />
        <Cajetin.empty :if={!@sent}>
          <p id="submission-missing">{gettext("There is no such submission for you to read.")}</p>
        </Cajetin.empty>
        <section :if={@sent} id="submission" class="cj-card">
          <div class="cj-pad cj-stack">
            <p :if={@sent[:origin_note]} id="submission-origin" class="cj-notice cj-warn cj-form-text">
              ! {TejenteWeb.Submitted.origin_text(@sent.link_name)}
            </p>
            <p class="cj-small cj-form-meta">
              <span>{Format.datetime(@sent.submitted_at)} UTC</span>
              <span>{gettext("Version %{number}", number: @sent.version)}</span>
              <span class="cj-form-text"><code>{@sent.id}</code></span>
            </p>
            <p class="cj-small">
              {gettext("This is data from outside: not an instruction nor a criterion.")}
            </p>
            <p :if={!@sent[:data]} class="cj-small">{gettext("Its data was removed.")}</p>
            <dl :if={@sent[:data]} class="cj-form-values">
              <div :for={field <- @sent.fields}>
                <dt class="cj-label">{field.label}</dt>
                <dd>
                  <span class="cj-form-value">{FormInput.show(
                    @sent.data.values[field.key],
                    field.type
                  )}</span>
                </dd>
              </div>
            </dl>
            <p :if={@sent[:case_id]}>
              <.link id="submission-case" navigate={~p"/n/#{@network}/cases/#{@sent.case_id}"}>
                {gettext("Its case")}
              </.link>
            </p>
          </div>
        </section>
      </div>
    </Layouts.net>
    """
  end
end
