defmodule TejenteWeb.Mcp.Pending do
  @moduledoc """
  The `pending` tool (ADR-072): everything waiting for this key, read only. It needs `knowledge.pending.read`,
  and each source runs only with the permission of what it lists. The calling key and the keys its owner
  offers go in as for a handoff (HO4).

  `action: "diagram"` answers the same items as a picture (DG13, DG16).
  """
  alias Tejente.Knowledge.Pending.Application.{Pending, Sources}
  alias Tejente.Knowledge.Shared.Application.Permissions
  alias TejenteWeb.Mcp.{Handoff, Picture, ToolKit}

  @permission Permissions.fetch!("knowledge.pending.read")

  def call(%{"action" => "diagram"} = args, session),
    do: Picture.call(args, session, :pending, :pending)

  def call(args, session),
    do:
      ToolKit.call(session, args, &read(session, &1, &2, &3),
        permission: @permission,
        tool: :pending
      )

  @doc "What `whoami` says of what waits for this key; `:forbidden` for one that may not call `pending`."
  def headline(%{assigns: %{deps: d, member: %{id: actor}}} = session) do
    if ToolKit.allowed?(session, @permission),
      do: read(session, d, actor, %{headline: true}),
      else: :forbidden
  end

  @doc """
  What `pending` answers to the key of `session` (`session.assigns`: `actor` and `network`), and what its
  picture draws (DG16). `extra` goes to the use case as options.
  """
  def read(session, d, actor, cmd, extra \\ %{}) do
    held = for s <- Sources.all(), ToolKit.allowed?(session, s.permission()), do: s.permission()
    opts = session |> Handoff.options() |> Map.merge(extra) |> Map.put(:permissions, held)

    with {:ok, result} <- Pending.run(d, actor, cmd, opts),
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
