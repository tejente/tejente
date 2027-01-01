defmodule Tejente.Shared.NetworkPackage.ClassificationTest do
  use ExUnit.Case, async: true

  alias Tejente.Shared.NetworkPackage.{Classification, Table}

  @schema %{"k.claims" => ["network_id", "id", "data", "seq"], "k.cache" => ["network_id"]}

  defp tables do
    [
      Table.travels("k.claims", "content",
        columns: ~w(network_id id data),
        left_out: %{"seq" => "renumbered"}
      ),
      Table.rebuilt("k.cache", "a cache")
    ]
  end

  test "NP1 a classification of every table and column has no gaps" do
    assert Classification.gaps(tables(), @schema) == []
  end

  test "NP1 a table without a class is a gap" do
    schema = Map.put(@schema, "k.new_table", ["network_id"])
    assert Classification.gaps(tables(), schema) == [{:unclassified_table, "k.new_table"}]
  end

  test "NP1 a column of a travelling table that is neither carried nor left out is a gap" do
    schema = Map.update!(@schema, "k.claims", &(&1 ++ ["api_secret"]))

    assert Classification.gaps(tables(), schema) ==
             [{:unclassified_column, "k.claims", "api_secret"}]
  end

  test "NP1 a class for a table or a column that does not exist, or declared twice, is a gap" do
    [claims, cache] = tables()
    twice = %{claims | columns: claims.columns ++ ["seq", "gone"]}
    extra = Table.left_out("k.dropped", "gone")
    gaps = Classification.gaps([twice, cache, extra, cache], @schema)

    assert {:unknown_table, "k.dropped"} in gaps
    assert {:unknown_column, "k.claims", "gone"} in gaps
    assert {:declared_twice, "k.claims", "seq"} in gaps
    assert {:declared_twice, "k.cache"} in gaps
  end

  test "NP1 a class or a column left out with no reason is a gap" do
    [claims, cache] = tables()

    gaps =
      Classification.gaps([%{claims | left_out: %{"seq" => ""}}, %{cache | reason: ""}], @schema)

    assert {:no_reason, "k.claims", "seq"} in gaps
    assert {:no_reason, "k.cache"} in gaps
  end

  test "NP4 what a document column must not carry is taken out, and nothing else" do
    table =
      Table.travels("k.work", "content",
        columns: ~w(data),
        redacted: %{"data" => [{["f", "claim"], "a lease"}]}
      )

    value = %{"f" => %{"claim" => %{"key" => "k"}, "title" => "t"}}

    assert Classification.redact(table, "data", value) == %{"f" => %{"title" => "t"}}
    assert Classification.redact(table, "data", %{"f" => nil}) == %{"f" => nil}
    assert Classification.redact(table, "data", nil) == nil
    assert Classification.redact(table, "other", value) == value
  end

  test "NP4 a document of another shape than declared is not carried whole" do
    table =
      Table.travels("k.subs", "content",
        columns: ~w(data),
        redacted: %{"data" => [{["f", "target", "$am", "vector"], "derived"}]}
      )

    for value <- [
          %{"f" => %{"target" => %{"$m" => [["vector", [1]]]}}},
          %{"f" => %{"target" => [["vector", [1]]]}},
          %{"f" => "text"},
          %{"g" => %{}},
          [%{"f" => %{}}],
          "text"
        ] do
      assert_raise ArgumentError, fn -> Classification.redact(table, "data", value) end
    end

    # nothing there to carry
    for value <- [%{}, %{"f" => nil}, %{"f" => %{"target" => %{}}}, nil] do
      assert Classification.redact(table, "data", value) == value
    end
  end

  test "NP1 the collections of a package are the tables that travel" do
    assert Classification.collections(tables()) == ["k.claims"]
  end
end
