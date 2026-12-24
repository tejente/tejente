defmodule TejenteWeb.InstanceScope do
  @moduledoc """
  The pages of the platform accounts, outside every network (WB20): `on_mount {InstanceScope, :header}`
  assigns what `Layouts.instance` shows (the name of the account and the address being seen).

  An account has no name: it is what comes before the `@` of its e-mail.
  """
  import Phoenix.Component, only: [assign: 2]

  alias Phoenix.LiveView
  alias Tejente.Shared.Authorization
  alias TejenteWeb.Setup

  # those of who administers the instance; `ops.outbox.manage` alone is the operator's
  @administration ~w(networks.network.list knowledge.ai_cost.read ops.mail.read)
  @menu @administration ++ ~w(ops.outbox.manage)

  @doc "The permissions of the tiles of the menu: an account with none of them has no menu."
  def menu_permissions, do: @menu

  @doc "Whether `actor` is a platform account: one that has a menu."
  def menu?(actor), do: Enum.any?(@menu, &Authorization.allowed?(actor, &1))

  @doc "What `Layouts.instance` needs from the assigns of a page."
  def header_assigns(assigns),
    do: Map.take(assigns, [:account_name, :administers?, :current_path])

  def on_mount(:header, _params, _session, socket) do
    socket =
      socket
      |> assign(
        account_name: name(socket.assigns.current_actor),
        administers?:
          Enum.any?(
            @administration,
            &Authorization.allowed?(socket.assigns.current_actor, &1)
          ),
        current_path: nil
      )
      # UX5: the language dropdown comes back to the address being seen
      |> LiveView.attach_hook(:current_path, :handle_params, &current_path/3)

    {:cont, socket}
  end

  defp name(actor),
    do: actor |> Setup.email() |> to_string() |> String.split("@") |> hd()

  defp current_path(_params, uri, socket) do
    %URI{path: path, query: query} = URI.parse(uri)
    path = if query, do: path <> "?" <> query, else: path
    {:cont, assign(socket, current_path: path)}
  end
end
