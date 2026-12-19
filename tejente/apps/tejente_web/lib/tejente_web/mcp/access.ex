defmodule TejenteWeb.Mcp.Access do
  @moduledoc """
  The `access` tool (ADR-069): each action is one use case of `Tejente.Knowledge.AccessRequests`. `list` and `get` need
  `knowledge.access.read`; `request`, `cancel` and `revoke` need `knowledge.access.write`, and `revoke`, a
  decision of the owner, also `knowledge.claim.decide`. Who may ask for what, see it and decide it stays in the
  use cases. Approving or rejecting is not here: it is `decide`, with the id of the request (`areq_…`).
  """
  alias Tejente.Knowledge.AccessRequests.Application.{Cancel, Get, List, Request, Revoke}
  alias Tejente.Knowledge.Shared.Application.Permissions
  alias TejenteWeb.Mcp.ToolKit

  @read Permissions.fetch!("knowledge.access.read")
  @write Permissions.fetch!("knowledge.access.write")
  @decide Permissions.fetch!("knowledge.claim.decide")

  # {use case, permissions, write?, the fields the action needs}
  @actions %{
    "request" => {Request, [@write], true, ["requestId", "area", "reason"]},
    "list" => {List, [@read], false, []},
    "get" => {Get, [@read], false, ["id"]},
    "cancel" => {Cancel, [@write], true, ["requestId", "id"]},
    "revoke" => {Revoke, [@write, @decide], true, ["requestId", "id", "reason"]}
  }

  def read_permission, do: @read

  def call(%{"action" => action} = args, session) do
    case Map.fetch(@actions, action) do
      {:ok, spec} ->
        dispatch(args, session, action, spec)

      :error ->
        ToolKit.failed(
          session,
          "invalid_input",
          ~s(access has no action "#{action}": action is request, list, get, cancel or revoke. ) <>
            "Approving or rejecting a request is decide, with its areq_ id."
        )
    end
  end

  def call(_args, session), do: ToolKit.missing(session, :access, "access", ["action"])

  defp dispatch(args, session, name, {use_case, permissions, write?, required}) do
    lacking = Enum.find(permissions, &(not ToolKit.allowed?(session, &1)))

    case Enum.reject(required, &Map.has_key?(args, &1)) do
      _ when lacking != nil ->
        ToolKit.forbidden(session, lacking)

      [] ->
        ToolKit.call(session, Map.delete(args, "action"), run(use_case),
          write: write?,
          tool: :access,
          input: args,
          dates: [:until]
        )

      missing ->
        ToolKit.missing(session, :access, name, missing)
    end
  end

  defp run(use_case), do: fn d, actor, cmd -> use_case.run(d, actor, cmd, %{}) end
end
