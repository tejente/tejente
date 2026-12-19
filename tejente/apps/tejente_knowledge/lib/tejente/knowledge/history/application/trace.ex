defmodule Tejente.Knowledge.History.Application.Trace do
  @moduledoc """
  trace: walks the dependency graph from a node (ADR-011). Read-only, no events. Nodes the actor cannot see
  are not shown but are counted: hiding them silently would make an impact look smaller than it is. Except the
  claims of an area the actor does not read (invisible or a door): those are not there at all, neither counted
  nor walked through (ADR-071).

  `cmd`: `id` (claim or external node), `direction` (`:up | :down | :both`,
  default `:down`), `depth` (1–10, default 3) and `types`.

  Returns `{:ok, %{root, nodes, hidden, summary}}`; each node carries `id`
  (or `"hidden-N"`), `parent`, `depth`, `link`, `direction` (`:up`: the parent
  depends on this node; `:down`: this node depends on the parent) and `claim`
  (`text`, `state`, `owner`, `area`) or `hidden: true`.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @default_depth 3
  @max_depth 10

  def default_depth, do: @default_depth
  def max_depth, do: @max_depth

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> trace(d, actor_id, cmd) end)

  defp trace(d, actor_id, cmd) do
    actor = Context.resolve!(d, actor_id)
    depth = validate_depth(cmd[:depth] || @default_depth)
    root = visible_root(d, actor, cmd.id)

    walked =
      d.graph.walk(d.scope, cmd.id, %{
        direction: cmd[:direction] || :down,
        depth: depth,
        types: cmd[:types],
        except_areas: Context.unread_areas(d, actor)
      })

    if !root and walked == [], do: Context.fail!(:not_found, "Node #{cmd.id} not found")

    claims = d.claims.get_many(d.scope, Enum.map(walked, & &1.node)) |> Map.new(&{&1.id, &1})

    initial = %{
      root: %{id: cmd.id, text: root && root.text, state: root && root.state},
      nodes: [],
      hidden: 0,
      summary: %{claims: 0, external: 0, by_state: %{}}
    }

    {result, _alias} =
      Enum.reduce(walked, {initial, %{}}, fn w, acc -> visit(d, actor, claims, w, acc) end)

    %{result | nodes: Enum.reverse(result.nodes)}
  end

  defp validate_depth(depth) do
    if not is_integer(depth) or depth < 1 or depth > @max_depth,
      do: Context.fail!(:invalid_input, "depth must be between 1 and #{@max_depth}")

    depth
  end

  defp visible_root(d, actor, id) do
    root = d.claims.get(d.scope, id)

    if root && !Context.can_see?(d, actor, root),
      do: Context.fail!(:not_found, "Node #{id} not found")

    root
  end

  defp visit(d, actor, claims, w, {result, alias}) do
    raw_parent = if w.via.from == w.node, do: w.via.to, else: w.via.from

    base = %{
      parent: Map.get(alias, raw_parent, raw_parent),
      depth: w.depth,
      link: w.via.type,
      direction: if(w.via.from == raw_parent, do: :up, else: :down)
    }

    c = claims[w.node]

    cond do
      c && !Context.can_see?(d, actor, c) ->
        placeholder = "hidden-#{result.hidden + 1}"
        node = Map.merge(base, %{id: placeholder, hidden: true})

        {%{result | nodes: [node | result.nodes], hidden: result.hidden + 1},
         Map.put(alias, w.node, placeholder)}

      c ->
        node =
          Map.merge(base, %{
            id: c.id,
            claim: %{text: c.text, state: c.state, owner: c.owner, area: c.area}
          })

        summary = %{
          result.summary
          | claims: result.summary.claims + 1,
            by_state: Map.update(result.summary.by_state, c.state, 1, &(&1 + 1))
        }

        {%{result | nodes: [node | result.nodes], summary: summary}, alias}

      true ->
        node = Map.put(base, :id, w.node)
        summary = %{result.summary | external: result.summary.external + 1}
        {%{result | nodes: [node | result.nodes], summary: summary}, alias}
    end
  end
end
