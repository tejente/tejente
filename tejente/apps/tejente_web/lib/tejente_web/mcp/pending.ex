defmodule TejenteWeb.Mcp.Pending do
  @moduledoc """
  The `pending` tool (ADR-072): everything waiting for this key, read only. It needs `knowledge.pending.read`,
  and each source runs only with the permission of what it lists. The calling key and the keys its owner
  offers go in as for a handoff (HO4).
  """
  alias Tejente.Knowledge.Pending.Application.{Pending, Sources}
  alias Tejente.Knowledge.Shared.Application.Permissions
  alias TejenteWeb.Mcp.{Handoff, ToolKit}

  @permission Permissions.fetch!("knowledge.pending.read")

  def call(args, session),
    do:
      ToolKit.call(session, args, &run(session, &1, &2, &3),
        permission: @permission,
        tool: :pending
      )

  @doc "What `whoami` says of what waits for this key; `:forbidden` for one that may not call `pending`."
  def headline(%{assigns: %{deps: d, member: %{id: actor}}} = session) do
    if ToolKit.allowed?(session, @permission),
      do: run(session, d, actor, %{headline: true}),
      else: :forbidden
  end

  defp run(session, d, actor, cmd) do
    held = for s <- Sources.all(), ToolKit.allowed?(session, s.permission()), do: s.permission()

    with {:ok, result} <-
           Pending.run(d, actor, cmd, Map.put(Handoff.options(session), :permissions, held)),
         do: {:ok, types_as_named(result)}
  end

  # The keys of `byType` are the names of the types, as `type` and `types` write them: not camel case.
  defp types_as_named(%{totals: %{by_type: by_type}} = result),
    do:
      put_in(
        result.totals.by_type,
        Map.new(by_type, fn {type, n} -> {Atom.to_string(type), n} end)
      )

  defp types_as_named(result), do: result
end
