defmodule Tejente.Knowledge.Gaps.Application.UpdateGap do
  @moduledoc """
  update_gap (ADR-037): give a gap without an area the area it belongs to, so its owner
  can decide it. A gap with no owner (`area: nil`) is refused by `close_gap`
  (`gap_unassigned`): assigning comes first, and that is what this use case does.

  `cmd`: `ids`, `action` (`:assign`) and `area`. Each item runs on its own and reports
  `ok`, `effects` or `error`, as `decide` does. No new entity: the gap keeps its history.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> update(d, actor_id, cmd) end)

  defp update(d, actor_id, cmd) do
    action = cmd[:action] || Context.fail!(:invalid_input, "action is required")
    if action != :assign, do: Context.fail!(:invalid_input, "Unknown action #{action}")

    area = cmd[:area] || Context.fail!(:invalid_input, "area is required")
    ids = cmd[:ids] || []
    if ids == [], do: Context.fail!(:invalid_input, "ids is required")

    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)

    if !Context.can_see_area?(d, actor, area),
      do: Context.fail!(:area_not_found, "Area #{area} not found")

    # Deciding where a gap belongs is deciding on it: the same rule as close_gap.
    :ok = Context.authorize(d, actor, area, "close_gap")

    context = Context.new(d, actor)
    %{results: Enum.map(ids, &assign(d, context, &1, area))}
  end

  defp assign(d, ctx, id, area) do
    effects = do_assign(d, ctx, id, area)
    %{id: id, ok: true, effects: effects}
  rescue
    e in DomainError ->
      %{id: id, ok: false, effects: [], error: %{code: e.code, message: e.message}}

    e ->
      %{
        id: id,
        ok: false,
        effects: [],
        error: %{code: :internal_error, message: Exception.message(e)}
      }
  end

  defp do_assign(d, ctx, id, area) do
    gap = d.gaps.get(d.scope, id) || Context.fail!(:not_found, "Gap #{id} not found")

    if gap.state not in [:predicted, :open],
      do: Context.fail!(:invalid_transition, "Gap #{id} is #{gap.state}")

    d.uow.in_area(d.scope, area, fn tx ->
      current = d.gaps.get(tx, id)

      :ok = d.gaps.save(tx, %{current | area: area})

      Context.emit(ctx, tx, "GapAssigned", "gap:#{id}", area, %{
        from: current.area,
        to: area,
        actor: ctx.actor.id
      })

      ["#{id} assigned to #{area}"]
    end)
  end
end
