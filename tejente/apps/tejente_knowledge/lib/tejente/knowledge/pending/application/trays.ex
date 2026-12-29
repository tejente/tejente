defmodule Tejente.Knowledge.Pending.Application.Trays do
  @moduledoc """
  What reading and keeping a tray share (PN12–PN16): the query of a key, the profile a tray is stored with,
  the fingerprint of what its items depend on besides the tables, and how they are computed, with the same
  sources as a direct read.
  """
  alias Tejente.Knowledge.Pending.Application.{ApplyChanges, Query, Sources}
  alias Tejente.Knowledge.Pending.Domain.Tray
  alias Tejente.Knowledge.Shared.Application.{Context, Deps, ReviewQueue}
  alias Tejente.Knowledge.Shared.Domain.NetworkConfig

  @doc "The query of `actor_id` with a key. `opts` as in `Pending.run/4`. Raises for an unknown actor."
  def query(%Deps{} = d, actor_id, opts) do
    actor = Context.resolve!(d, actor_id)
    name = Map.get(opts, :key, "web")

    areas =
      for a <- d.areas.tree(d.scope, nil), Context.can_see_area?(d, actor, a.id), do: a.id

    %Query{
      actor: actor,
      key: %{name: name, id: Map.get(opts, :key_id, name)},
      available: Map.get(opts, :available, []),
      permissions: Map.fetch!(opts, :permissions),
      areas: areas,
      now: Context.now(d)
    }
  end

  @doc "The query of a stored tray and the deps to run it with, or `:gone` when its actor is no more."
  def query_of(%Deps{} = d, %Tray{} = tray) do
    d = with_ceiling(d, tray)

    opts = %{
      key: tray.key_name,
      key_id: tray.key_id,
      available: tray.available,
      permissions: tray.permissions
    }

    case Context.run(fn -> query(d, tray.actor_id, opts) end) do
      {:ok, q} -> {d, q}
      {:error, _} -> :gone
    end
  end

  @doc "The tray of this query, not yet built."
  def profile(%Deps{} = d, %Query{} = q) do
    %Tray{
      key_id: q.key.id,
      key_name: q.key.name,
      actor_id: q.actor.id,
      available: Enum.sort(q.available),
      permissions: Enum.sort(q.permissions),
      ceiling: ceiling(d, q.actor.id)
    }
  end

  # What the actor may do in an area changes what the sources list: deciding, renewing, and `share`, which
  # shows the documents restricted to others.
  @actions ~w(approve close_gap renew share)

  @doc """
  Everything besides the tables that the items depend on: it changes with a role granted, revoked or lapsed,
  an access that ends, a new owner or delegation, the default audience of an area, with what the key holds and
  with the types a release knows, so a tray built by another one is built again.
  """
  def fingerprint(%Deps{} = d, %Query{} = q) do
    # every area, seen or not: who decides an access request is told of it without seeing the area
    areas = d.areas.tree(d.scope, nil)

    data = {
      q.actor.id,
      q.actor.kind,
      Enum.sort(q.actor.roles),
      profile(d, q),
      Enum.sort(q.areas),
      for(action <- @actions, do: Enum.sort(ReviewQueue.may(d, q.actor, areas, action))),
      # what was written under an audience keeps it: a new default may hide it in an area still seen
      Enum.sort(for a <- areas, a.id in q.areas, do: {a.id, a.policy.default_visibility}),
      # an area being retired takes no write, and what could not be closed there is not listed (PN26)
      Enum.sort(for a <- areas, a.id in q.areas, a.status == :retiring, do: a.id),
      d.config.expiry_warning,
      Enum.map(Sources.all(), & &1.type()),
      # when a pointer goes stale (PT34)
      d.config.pointer_freshness_days
    }

    :sha256 |> :crypto.hash(:erlang.term_to_binary(data, [:deterministic])) |> Base.encode16()
  end

  @doc "Whether a stored tray is ready and nothing besides the tables changed since it was built."
  def current?(%Deps{} = d, %Query{} = q, %Tray{} = tray),
    do:
      tray.ready and not ApplyChanges.due?(tray, q.now) and
        tray.fingerprint == fingerprint(d, q)

  @doc "The sources the key may run."
  def held(%Query{} = q, sources \\ Sources.all()),
    do: Enum.filter(sources, &Query.may?(q, &1.permission()))

  @doc "The items of `sources` as they are stored: placed, without text or what describes them."
  def compute(%Deps{} = d, %Query{} = q, sources) do
    sources
    |> Enum.flat_map(& &1.items(d, q, :all))
    |> Enum.map(&%{placed(&1, q) | raw: nil})
  end

  @doc "The next instant at which the items of each of `sources` that waits for the clock change, by type."
  def next_changes(%Deps{} = d, %Query{} = q, sources),
    do: for(s <- sources, timed?(s), into: %{}, do: {s.type(), s.next_change(d, q)})

  @doc "The earliest of those instants, or nil: the `due_at` of a tray."
  def earliest(next_changes),
    do:
      next_changes |> Map.values() |> Enum.reject(&is_nil/1) |> Enum.min(DateTime, fn -> nil end)

  def timed?(source),
    do: Code.ensure_loaded?(source) and function_exported?(source, :next_change, 2)

  @doc "The name of an area the actor does not see is not given, even where the thing itself reaches it."
  def placed(item, %Query{} = q),
    do: if(item.area in q.areas, do: item, else: %{item | area: nil})

  # The most a read-only key allows (RP16) is set at the edge: kept with the tray to compute as the key reads.
  defp ceiling(%{scope: %{handle: %NetworkConfig{key_ceilings: ceilings}}}, actor_id),
    do: ceilings[actor_id]

  defp ceiling(_d, _actor_id), do: nil

  defp with_ceiling(
         %{scope: %{handle: %NetworkConfig{} = config} = scope} = d,
         %Tray{ceiling: ceiling} = tray
       )
       when not is_nil(ceiling) do
    config = %{config | key_ceilings: Map.put(config.key_ceilings, tray.actor_id, ceiling)}
    %{d | scope: %{scope | handle: config}}
  end

  defp with_ceiling(d, _tray), do: d
end
