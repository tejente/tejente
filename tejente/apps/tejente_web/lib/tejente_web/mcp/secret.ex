defmodule TejenteWeb.Mcp.Secret do
  @moduledoc """
  The `secret` tool (ADR-104): `request` and `cancel` need `knowledge.secret.write`, `list` needs
  `knowledge.secret.read`. No action sends or reads a secret: revealing exists only on the signed-in web screen.
  What it answers once is the paste link, which only lets whoever holds it write.

  No `requestId`: keeping the answer to repeat it would keep the token of the link. A retried `request` makes a
  second one, which can be cancelled.
  """
  alias Tejente.Knowledge.Secrets.Application.{Cancel, ListMine, RequestSecret}
  alias Tejente.Knowledge.Shared.Application.Permissions
  alias Tejente.Shared.Actor
  alias TejenteWeb.{Mail, SignedLinks}
  alias TejenteWeb.Mcp.ToolKit

  @read Permissions.fetch!("knowledge.secret.read")
  @write Permissions.fetch!("knowledge.secret.write")

  # {permission, the fields the action needs}
  @actions %{
    "request" => {@write, ["subject", "email"]},
    "list" => {@read, []},
    "cancel" => {@write, ["secretId"]}
  }

  def read_permission, do: @read
  def write_permission, do: @write

  def call(%{"action" => action} = args, session) do
    case Map.fetch(@actions, action) do
      {:ok, {permission, required}} ->
        dispatch(args, session, action, permission, required)

      :error ->
        ToolKit.failed(
          session,
          "invalid_input",
          ~s(secret has no action "#{action}": action is request, list or cancel. ) <>
            "A secret is never sent or read through this tool."
        )
    end
  end

  def call(_args, session), do: ToolKit.missing(session, :secret, "secret", ["action"])

  defp dispatch(args, session, action, permission, required) do
    case Enum.reject(required, &Map.has_key?(args, &1)) do
      [] ->
        ToolKit.call(session, Map.delete(args, "action"), run(action, session),
          permission: permission,
          tool: :secret,
          input: args
        )

      missing ->
        ToolKit.missing(session, :secret, action, missing)
    end
  end

  defp run("request", session) do
    %{actor: key, network: network} = session.assigns

    fn d, actor, cmd ->
      cmd = %{
        subject: cmd.subject,
        recipient_email: cmd.email,
        ttl_seconds: cmd[:hours] && cmd.hours * 3600,
        mail?: Mail.enabled?(),
        owner_user_id: Actor.principal_id(key)
      }

      with {:ok, asked} <- RequestSecret.run(d, actor, cmd) do
        {:ok,
         %{
           secret_id: asked.secret_id,
           paste_url: "#{SignedLinks.base()}/s/paste##{network}.#{asked.token}",
           expires_at: asked.expires_at
         }}
      end
    end
  end

  defp run("list", session) do
    user_id = Actor.principal_id(session.assigns.actor)
    fn d, actor, cmd -> ListMine.run(d, actor, Map.put(cmd, :owner_user_id, user_id)) end
  end

  defp run("cancel", session) do
    user_id = Actor.principal_id(session.assigns.actor)
    fn d, actor, cmd -> Cancel.run(d, actor, Map.put(cmd, :owner_user_id, user_id)) end
  end
end
