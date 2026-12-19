defmodule Tejente.Knowledge.Pending.Application.Today do
  @moduledoc """
  PN22: what waits for a person, the sum of what waits for each of their agents, for the «Today» screen of the
  panel. Read only, and nothing is asked for: no tray is created by looking.

  `agents`: `[%{deps, key, key_id, permissions}]`, each with the deps of the network as that key reaches it
  (RP16); `opts`: `available` (HO4). Each agent is read as `pending` reads it (its tray when it is up to date
  and nothing waits to be applied, every item read again from its source; else the sources), so nothing the
  person does not see is here.

  One item of several agents is shown once, with the agents it waits for (`via`, their names) at its most
  urgent. What one agent is told and another covers is one matter (PN6). `:per_type` items of each type are
  described (20 by default); `total` and the total of each type count all of them.

  Returns `%{total, groups: [%{type, total, items: [%{item, via}]}]}`, `item` a described
  `Tejente.Knowledge.Pending.Domain.Item`, groups in the order of their first item.
  """
  alias Tejente.Knowledge.Pending.Application.{Sources, Trays}
  alias Tejente.Knowledge.Pending.Domain.Board
  alias Tejente.Knowledge.Shared.Application.Context
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @per_type 20

  @spec run(String.t(), [map()], map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(actor_id, agents, opts \\ %{}),
    do: Context.run(fn -> today(actor_id, agents, opts) end)

  defp today(actor_id, agents, opts) do
    read = Enum.map(agents, &read(actor_id, &1, opts))
    rows = rows(read)
    by_type = Enum.group_by(rows, & &1.item.type)
    per_type = opts[:per_type] || @per_type

    shown = rows |> Enum.map(& &1.item.type) |> Enum.uniq()
    pages = Map.new(shown, &{&1, Enum.take(by_type[&1], per_type)})
    described = described(read, shown |> Enum.flat_map(&pages[&1]))

    groups =
      for type <- shown do
        %{
          type: type,
          total: length(by_type[type]),
          items:
            for(
              row <- pages[type],
              item = described[ref(row)],
              do: %{item: item, via: row.via}
            )
        }
      end

    %{total: length(rows), groups: groups}
  end

  defp read(actor_id, agent, opts) do
    d = agent.deps

    q =
      Trays.query(d, actor_id, %{
        key: agent.key,
        key_id: agent.key_id,
        available: opts[:available] || [],
        permissions: agent.permissions
      })

    sources = Trays.held(q, Sources.all())
    %{d: d, q: q, sources: sources, items: Board.merge(items(d, q, sources))}
  end

  # The tray of the key when nothing is pending of being applied to it: what it holds is read again, object
  # by object. Else the sources.
  defp items(d, q, sources) do
    case d.trays && d.trays.get(d.scope, q.key.id) do
      %{ready: true} = tray ->
        if Trays.current?(d, q, tray) and d.trays.changes(d.scope, 1) == [],
          do: kept(d, q, sources),
          else: direct(d, q, sources)

      _ ->
        direct(d, q, sources)
    end
  end

  defp kept(d, q, sources) do
    stored = d.trays.items(d.scope, q.key.id)

    for source <- sources,
        mine = Enum.filter(stored, &(&1.type == source.type())),
        mine != [],
        item <- source.items(d, q, mine),
        do: Trays.placed(item, q)
  end

  defp direct(d, q, sources),
    do: sources |> Enum.flat_map(& &1.items(d, q, :all)) |> Enum.map(&Trays.placed(&1, q))

  # One row per matter, with who it waits for, in the order of `pending`.
  defp rows(read) do
    all = for {agent, index} <- Enum.with_index(read), item <- agent.items, do: {item, index}

    merged =
      all
      |> Enum.group_by(fn {item, _} -> {item.type, item.id, item.variant} end)
      |> Enum.map(fn {_, found} ->
        # its most urgent: the same matter may block through one agent and not through another
        {item, index} = Enum.min_by(found, fn {item, _} -> Board.key(item) end)
        covers = found |> Enum.flat_map(fn {i, _} -> i.covers end) |> Enum.uniq()
        indexes = found |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> Enum.sort()

        %{
          item: %{item | covers: covers},
          owner: index,
          via: Enum.map(indexes, &Enum.at(read, &1).q.key.name)
        }
      end)

    kept = merged |> Enum.map(& &1.item) |> Board.merge() |> MapSet.new(&{&1.type, &1.id})

    merged
    |> Enum.filter(&MapSet.member?(kept, {&1.item.type, &1.item.id}))
    |> Enum.sort_by(&{Board.key(&1.item), &1.item.variant})
  end

  defp ref(%{item: item, owner: owner}), do: {owner, item.type, item.id, item.variant}

  # The items of the screen, described by their sources with the agent each was read with.
  defp described(read, rows) do
    for {owner, rows} <- Enum.group_by(rows, & &1.owner),
        agent = Enum.at(read, owner),
        source <- agent.sources,
        mine = for(r <- rows, r.item.type == source.type(), do: r.item),
        mine != [],
        item <- source.present(agent.d, agent.q, mine),
        into: %{},
        do: {{owner, item.type, item.id, item.variant}, item}
  end
end
