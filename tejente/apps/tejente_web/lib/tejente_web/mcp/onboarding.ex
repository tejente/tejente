defmodule TejenteWeb.Mcp.Onboarding do
  @moduledoc """
  The `onboarding` tool (ADR-130): `guide` and `decline`, both with `knowledge.claim.read`, since the only thing
  they write is what the caller itself answered.
  """
  alias Tejente.Knowledge.Onboarding.Application.{Decline, Guide}
  alias Tejente.Knowledge.Shared.Application.Permissions
  alias TejenteWeb.Mcp.ToolKit

  @read Permissions.fetch!("knowledge.claim.read")
  @actions %{"guide" => Guide, "decline" => Decline}

  def call(%{"action" => action} = args, session) do
    case Map.fetch(@actions, action) do
      {:ok, use_case} ->
        ToolKit.call(
          session,
          Map.delete(args, "action"),
          fn d, actor, _cmd -> use_case.run(d, actor) end,
          permission: @read,
          tool: :onboarding,
          input: args
        )

      :error ->
        ToolKit.failed(
          session,
          "invalid_input",
          ~s(onboarding has no action "#{action}": action is guide or decline.)
        )
    end
  end

  def call(_args, session), do: ToolKit.missing(session, :onboarding, "onboarding", ["action"])
end
