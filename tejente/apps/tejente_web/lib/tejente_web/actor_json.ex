defmodule TejenteWeb.ActorJSON do
  @moduledoc "Public view of an actor: `GET /api/me` and the MCP `whoami` tool (AUTH7, AUTH10)."
  alias Tejente.Shared.Actor

  def render(%Actor{} = actor) do
    %{
      kind: actor.kind,
      id: actor.id,
      on_behalf_of: actor.on_behalf_of,
      network: actor.network,
      permissions: permissions(actor.permissions)
    }
  end

  defp permissions(:all), do: ["*"]
  defp permissions(set), do: set |> MapSet.to_list() |> Enum.sort()
end
