defmodule TejenteWeb.Connect.Components do
  @moduledoc """
  What the screen Conectar and step 2 of the onboarding of a network show alike: the address of the MCP of a
  network, the assistants to choose from and a text to copy.
  """
  use TejenteWeb, :html

  alias TejenteWeb.Cajetin

  @doc "The address of the MCP of a network."
  @spec mcp_url(String.t()) :: String.t()
  def mcp_url(network) do
    TejenteWeb.Endpoint.url()
    |> String.trim_trailing("/")
    |> Kernel.<>("/n/#{network}/mcp")
  end

  @doc "One button per assistant; a click sends `pick_client`."
  attr :clients, :list, required: true
  attr :selected, :string, required: true
  attr :disabled, :list, default: []

  def client_pills(assigns) do
    ~H"""
    <div id="clients" class="cj-pills">
      <button
        :for={c <- @clients}
        type="button"
        class="cj-pill"
        data-client={c.id}
        aria-pressed={to_string(@selected == c.id)}
        disabled={c.id in @disabled}
        phx-click="pick_client"
        phx-value-client={c.id}
      >
        {c.label}
      </button>
    </div>
    """
  end

  @doc "A text in a box with its copy button; `id` is the one of the text, `name` what the button is called."
  attr :id, :string, required: true
  attr :text, :string, required: true
  attr :name, :string, default: nil

  def copy_box(assigns) do
    ~H"""
    <div class="cj-code">
      <pre id={@id} phx-no-format>{@text}</pre>
      <Cajetin.button
        type="button"
        aria-label={@name}
        phx-click={JS.dispatch("tejente:copy", to: "#" <> @id)}
      >
        {gettext("Copy")}
      </Cajetin.button>
    </div>
    """
  end
end
