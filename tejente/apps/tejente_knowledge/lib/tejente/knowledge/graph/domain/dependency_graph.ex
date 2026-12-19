defmodule Tejente.Knowledge.Graph.Domain.DependencyGraph do
  @moduledoc """
  Edges between claims and external nodes (ADR-008/022).
  `walk/3` is breadth first: `:up` follows outgoing edges (what a node depends
  on), `:down` incoming ones (what depends on it).
  """
  alias Tejente.Knowledge.Shared.Domain.Tx

  @type edge :: %{
          from: String.t(),
          to: String.t(),
          type: :depends_on | :uses | :applies | :translates
        }
  @type walk_opts :: %{
          required(:direction) => :up | :down | :both,
          required(:depth) => pos_integer(),
          required(:types) => [atom()] | nil,
          optional(:except_areas) => [String.t()]
        }
  @type step :: %{node: String.t(), depth: pos_integer(), via: edge()}
  @type dependents :: %{area: String.t(), visibility: String.t(), count: pos_integer()}
  @type area_links :: %{
          from_area: String.t(),
          from_visibility: String.t(),
          to_area: String.t(),
          to_visibility: String.t(),
          count: pos_integer()
        }

  @typedoc "How many links join two groups of claims: each end with its area, tag and visibility."
  @type group_links :: %{
          from_area: String.t(),
          from_tag: String.t() | nil,
          from_visibility: String.t(),
          to_area: String.t(),
          to_tag: String.t() | nil,
          to_visibility: String.t(),
          count: pos_integer()
        }

  @typedoc "A link with the area and visibility of the claim at its far end."
  @type frontier_link :: %{
          from: String.t(),
          to: String.t(),
          type: :depends_on | :uses | :applies | :translates,
          area: String.t(),
          visibility: String.t()
        }

  @doc "Whether the edge exists."
  @callback exists?(Tx.reader(), edge()) :: boolean()

  @doc "Adds the edge once."
  @callback add(Tx.t(), edge()) :: :ok

  @doc """
  How many claims link to each of `nodes`, grouped by the area and visibility of the claim that
  links, sorted by both (MG5): the caller keeps the groups a member can see. A claim counts once
  whatever its links; external nodes are not claims; a node nobody depends on is absent.
  """
  @callback in_degrees(Tx.reader(), nodes :: [String.t()]) :: %{String.t() => [dependents()]}

  @doc """
  How many links of `types` (`nil`: any) join claims of different areas, grouped by the area and
  visibility of both ends and sorted by them (MG1): the caller keeps the groups a member can see,
  so no claim is loaded (MG12). Links to external nodes and within one area are left out.
  """
  @callback area_link_counts(Tx.reader(), types :: [atom()] | nil) :: [area_links()]

  @doc """
  The links with at least one end among the claims of `areas`, grouped by the area, tag and
  visibility of both ends and sorted by them (MG3): the lines between the groups of an area and its
  bundles to other areas, without loading claims (MG12). `by: :tag` splits the ends inside `areas`
  by tag (a link counts once per pair of tags; `nil` without tags), and an end outside them has no
  tag; `by: :area` splits neither. Links within one group and to external nodes are left out.
  """
  @callback group_link_counts(Tx.reader(), areas :: [String.t()], by :: :area | :tag) :: [
              group_links()
            ]

  @doc """
  One step of a search from many nodes at once (MG6): the links of `types` (`nil`: any) that leave
  (`:up`) or enter (`:down`) `nodes`, when the other end is a claim, with that claim's area and
  visibility, so the caller knows who sees it without loading it (MG12). In no order.
  """
  @callback frontier(Tx.reader(), nodes :: [String.t()], :up | :down, types :: [atom()] | nil) ::
              [frontier_link()]

  @doc "Re-points every edge of `from` to `to` (merge), dropping self-loops and duplicates."
  @callback repoint(Tx.t(), from :: String.t(), to :: String.t()) :: :ok

  @doc """
  Breadth-first walk, each node once. A claim of one of `except_areas` is left out as if it were not
  there: it is not a step and nothing is reached through it.
  """
  @callback walk(Tx.reader(), start :: String.t(), walk_opts()) :: [step()]

  @doc """
  Every node that depends on `node`, directly or not, through links of `types` (`nil`: any) up to
  `depth` steps: the nodes of `walk/3` with `direction: :down`, in no order and without the links,
  for a read that only counts them (MG12).
  """
  @callback reach(
              Tx.reader(),
              node :: String.t(),
              types :: [atom()] | nil,
              depth :: pos_integer()
            ) ::
              [String.t()]

  @doc "Whether a path of the given types leads from `from` to `to` (cycle detection)."
  @callback has_path?(Tx.reader(), from :: String.t(), to :: String.t(), types :: [atom()]) ::
              boolean()
end
