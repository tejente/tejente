defmodule Tejente.Knowledge.Pointers.Application.Health do
  @moduledoc """
  pointer_health (PT30, PT32, PT33, ADR-063): background process. For each active pointer:

  - one not verified in `pointer_freshness_days` becomes `stale` (and one that is fresh again stops being so);
  - a broken or stale one tells the owner of its area with a handoff, once per episode;
  - an episode the owner has not answered in `pointer_unanswered_days` opens a gap in the area.

  A pointer whose area is being retired or whose destination is gone is left alone. Safe to re-run: each step is
  re-checked in its own transaction and remembered in the pointer, so a pass that repeats adds nothing.
  Returns `{:ok, %{stale: [pointer_id], notified: [pointer_id], failed: [pointer_id], gaps: [gap_id]}}`;
  `failed` are the owners who could not be told, tried again next pass.
  """
  alias Tejente.Knowledge.Pointers.Application.{Indexing, Notices}
  alias Tejente.Knowledge.Pointers.Domain.Pointer
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, _opts \\ %{}), do: Context.run(fn -> sweep(d) end)

  defp sweep(d) do
    {d, {active, missing}} =
      Deps.deciding(d, &look/1, fn {active, missing} ->
        missing != [] or Enum.any?(active, &to_do?(d, &1))
      end)

    # the pointers with no vector yet, so that claims can suggest them (ADR-064)
    Enum.each(missing, &Indexing.refresh(d, &1))

    Enum.reduce(active, %{stale: [], notified: [], failed: [], gaps: []}, &check(d, &1, &2))
  end

  defp look(d) do
    active = d.pointers.list(d.scope, %{states: [:active]}) |> Enum.filter(&checked?(d, &1))
    {active, Indexing.missing(d, active)}
  end

  # whether this pass may write or tell something about it, by what the list says
  defp to_do?(d, %Pointer{episode: episode} = pointer) do
    ages? =
      case Pointer.health_at(pointer, Context.now(d), d.config.pointer_freshness_days) do
        :stale -> not match?(%{kind: :stale}, episode)
        :ok -> pointer.health == :stale
        _ -> false
      end

    ages? or
      (episode != nil and
         (episode.notified_at == nil or (episode.gap_id == nil and unanswered_due?(d, episode))))
  end

  defp unanswered_due?(d, episode) do
    since = episode.notified_at || episode.since
    DateTime.diff(Context.now(d), since) >= d.config.pointer_unanswered_days * 86_400
  end

  defp checked?(d, pointer) do
    case d.areas.get(d.scope, pointer.area) do
      %{status: status} when status != :retiring ->
        d.entities.get(d.scope, pointer.destination) != nil

      _ ->
        false
    end
  end

  defp check(d, candidate, done) do
    done =
      case age(d, candidate) do
        :went_stale -> Map.update!(done, :stale, &(&1 ++ [candidate.id]))
        _ -> done
      end

    done =
      case Notices.tell_owner(d, candidate.id) do
        :told -> Map.update!(done, :notified, &(&1 ++ [candidate.id]))
        :failed -> Map.update!(done, :failed, &(&1 ++ [candidate.id]))
        :nothing -> done
      end

    case unanswered(d, d.pointers.get(d.scope, candidate.id)) do
      nil -> done
      gap -> Map.update!(done, :gaps, &(&1 ++ [gap]))
    end
  end

  # The change of health the clock or the network's days bring.
  defp age(d, candidate) do
    ctx = Context.new(d, Context.scheduler())

    d.uow.in_area(d.scope, candidate.area, fn tx ->
      case d.pointers.get(tx, candidate.id) do
        %Pointer{state: :active} = pointer -> age(d, ctx, tx, pointer)
        _ -> :unchanged
      end
    end)
  end

  # Shared deps got here because the pass found nothing to do: what changed since is left to the next one
  # (PF13), as nothing is loaded under the lock.
  defp age(%Deps{current: load}, _ctx, _tx, _pointer) when load != nil, do: :unchanged

  defp age(d, ctx, tx, pointer) do
    case Pointer.health_at(pointer, Context.now(d), d.config.pointer_freshness_days) do
      :stale -> go_stale(d, ctx, tx, pointer)
      :ok when pointer.health == :stale -> freshen(d, ctx, tx, pointer)
      _ -> :unchanged
    end
  end

  defp go_stale(_d, _ctx, _tx, %{episode: %{kind: :stale}}), do: :unchanged

  defp go_stale(d, ctx, tx, pointer) do
    stale = Pointer.mark_stale(pointer, ctx.actor.id, Context.now(d))
    :ok = d.pointers.save(tx, stale)
    Context.emit(ctx, tx, "PointerStale", "pointer:#{pointer.id}", pointer.area, %{})
    :went_stale
  end

  defp freshen(d, ctx, tx, pointer) do
    Notices.close_gap(d, ctx, tx, pointer)
    :ok = d.pointers.save(tx, Pointer.freshen(pointer))
    :freshened
  end

  defp unanswered(d, %Pointer{state: :active, episode: %{gap_id: nil} = episode} = pointer) do
    if unanswered_due?(d, episode) do
      d = Deps.current(d)
      if not Notices.answered?(d, pointer), do: Notices.open_gap(d, pointer)
    end
  end

  defp unanswered(_d, _pointer), do: nil
end
