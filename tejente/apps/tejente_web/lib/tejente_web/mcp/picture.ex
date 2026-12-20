defmodule TejenteWeb.Mcp.Picture do
  @moduledoc """
  The answer of a tool that draws (DG1, DG13, ADR-090): the image and a link that draws it again. The tool
  that calls it says which picture; the permissions are those of `Diagrams.permissions/1`.
  """
  alias TejenteWeb.Diagrams
  alias TejenteWeb.Mcp.ToolKit

  @doc "`args` of `tool` with its `action`, answered with the picture of `kind`."
  def call(args, session, tool, kind) do
    case Enum.find(Diagrams.permissions(kind), &(not ToolKit.allowed?(session, &1))) do
      nil ->
        ToolKit.call(session, Map.delete(args, "action"), &draw(session, kind, &1, &2, &3),
          tool: tool,
          input: args,
          reply: &reply/1
        )

      permission ->
        ToolKit.forbidden(session, permission)
    end
  end

  defp draw(session, kind, deps, actor_id, cmd) do
    %{actor: actor, network: network} = session.assigns
    drawing = %{deps: deps, member_id: actor_id, actor: actor, network: network}
    language = Map.get(cmd, :language, "en")

    with {:ok, %{png: png, id: id}} <- Diagrams.picture(drawing, kind, cmd, language) do
      filters = Map.take(cmd, Diagrams.filters(kind))
      {url, expires_at} = Diagrams.link(drawing, kind, id, language, filters)
      {:ok, %{png: png, url: url, expires_at: expires_at}}
    end
  end

  # image and link, and no structured content: a client that shows that would leave the image out
  defp reply(%{png: png, url: url, expires_at: expires_at}) do
    link = %{url: url, expiresAt: DateTime.to_iso8601(expires_at)}

    %{
      content: [
        %{type: :text, text: JSON.encode!(link)},
        %{type: :image, data: Base.encode64(png), mimeType: "image/png"}
      ]
    }
  end
end
