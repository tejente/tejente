defmodule Tejente.Knowledge.Handoffs.Application.Inbox do
  @moduledoc """
  HO2, HO4, HO11: the handoffs the actor sent or received, newest first. `cmd`: `handoff_id`,
  `pending_only`, `limit` (1–100, default 20), `cursor`. `opts`: `key`, `key_id`, `available` (ids of the
  keys the actor offers). A superseded one is listed only to its sender; by `handoff_id`, to both sides.

  Returns `{:ok, %{handoffs, total, next_cursor}}` (PG2, PG3): `total` counts everything that matches and
  `next_cursor` is there while there is more. The cursor holds the sort key of the last handoff shown, so
  one that gets a message between two pages moves to the top and is not repeated further down.

  Only the handoffs shown are presented: their anchors are read, the works at once (PF5). `count/3` answers
  how many wait for the key and reads no anchor.
  """
  alias Tejente.Knowledge.Handoffs.Application.Support
  alias Tejente.Knowledge.Handoffs.Domain.Handoff
  alias Tejente.Knowledge.Shared.Application.{Context, Deps, Page}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @default 20
  @max 100

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, opts \\ %{}),
    do: Context.run(fn -> inbox(d, actor_id, cmd, opts) end)

  @doc "HO8: how many handoffs wait for this key, `{:ok, %{total}}`. `opts` as in `run/4`."
  @spec count(Deps.t(), String.t(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def count(%Deps{} = d, actor_id, opts \\ %{}) do
    Context.run(fn ->
      actor = Context.resolve!(d, actor_id)
      %{total: length(matching(d, actor, %{pending_only: true}, opts))}
    end)
  end

  defp inbox(d, actor_id, cmd, opts) do
    actor = Context.resolve!(d, actor_id)
    limit = Page.limit!(cmd[:limit], @default, @max)
    from = Page.cursor!(:inbox, cmd[:cursor], &position?/1)
    matching = matching(d, actor, cmd, opts)

    {shown, more} =
      matching
      |> Enum.filter(fn {key, _handoff} -> is_nil(from) or key > from end)
      |> Enum.split(limit)

    views = views(d, actor, Enum.map(shown, &elem(&1, 1)), opts)
    result = %{handoffs: views, total: length(matching)}

    if more == [],
      do: result,
      else:
        Map.put(
          result,
          :next_cursor,
          shown |> List.last() |> elem(0) |> then(&Page.encode(:inbox, &1))
        )
  end

  defp views(d, actor, handoffs, opts) do
    key = Support.key(opts)
    works = Support.works(d, handoffs)
    Enum.map(handoffs, &Support.present(d, &1, actor, key, opts[:available] || [], works))
  end

  # `{sort key, handoff}` of everything listed, newest last message first.
  defp matching(d, actor, cmd, opts) do
    now = Context.now(d)
    key = Support.key(opts)

    d.handoffs.list(d.scope, %{sides: [actor.id | actor.roles]})
    |> Enum.filter(
      &(Handoff.participant?(&1, actor) and not Handoff.expired?(&1, now) and
          (!cmd[:handoff_id] or &1.id == cmd.handoff_id) and
          listed?(&1, actor, cmd[:handoff_id]) and
          (!cmd[:pending_only] or Handoff.pending?(&1, actor, key, opts[:available] || [])))
    )
    |> Enum.map(&{sort_key(&1), &1})
    |> Enum.sort_by(&elem(&1, 0))
  end

  defp listed?(handoff, actor, asked_id),
    do: asked_id != nil or handoff.sender == actor.id or not Handoff.superseded?(handoff)

  defp sort_key(handoff),
    do: {-DateTime.to_unix(List.last(handoff.messages).at, :microsecond), handoff.id}

  defp position?({stamp, id}), do: is_integer(stamp) and is_binary(id)
  defp position?(_key), do: false
end
