defmodule Tejente.Knowledge.Postgres.WalkEachPropertiesTest do
  @moduledoc """
  PF28 (SPRINT-161): the walk from several claims at once against the walk of one claim at a time, on random
  graphs with cycles. The reference is the walk of the in-memory graph, which goes claim by claim.
  """
  use ExUnit.Case, async: false
  use ExUnitProperties

  import Tejente.Knowledge.Test.Contracts.Helpers,
    only: [claim: 2, dep: 3, save_claims: 2, add_edges: 2]

  alias Tejente.Knowledge.Test.{Fixture, Postgres}

  setup_all do: Postgres.real_connections()

  @ids for n <- 1..8, do: "claim_#{n}"
  @areas ["regulations", "projects"]

  property "PF28 walking from several claims at once gives each the steps it gets alone" do
    check all(
            areas <- list_of(member_of(@areas), length: length(@ids)),
            edges <- list_of(edge(), max_length: 20),
            # six of eight ids: the default of ten tries in a row gives up now and then
            starts <- uniq_list_of(member_of(@ids), min_length: 1, max_length: 6, max_tries: 500),
            direction <- member_of([:up, :down, :both]),
            depth <- integer(1..4),
            types <- member_of([nil, [:depends_on], [:depends_on, :uses]]),
            except <- member_of([[], ["projects"]]),
            max_runs: 40
          ) do
      claims = Enum.zip_with(@ids, areas, &claim(&1, area: &2))
      one_by_one = seed(Fixture.setup(), claims, edges)
      at_once = seed(Postgres.world(), claims, edges)

      opts = %{direction: direction, depth: depth, types: types, except_areas: except}

      expected =
        Map.new(starts, &{&1, one_by_one.graph.walk(one_by_one.scope, &1, opts)})

      assert at_once.graph.walk_each(at_once.scope, starts, opts) == expected
    end
  end

  defp edge do
    gen all(
          from <- integer(0..7),
          step <- integer(1..7),
          type <- member_of([:depends_on, :uses, :refines])
        ) do
      dep(Enum.at(@ids, from), Enum.at(@ids, rem(from + step, 8)), type)
    end
  end

  defp seed(w, claims, edges) do
    save_claims(w, claims)
    add_edges(w, Enum.uniq(edges))
    w.d
  end
end
