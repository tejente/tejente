defmodule Tejente.Knowledge.Imports.PackageValuesTest do
  # NI3, NI4 (SPRINT-181): what a column, a stored document and a reference of a package may be.
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Imports.Domain.References
  alias Tejente.Knowledge.Imports.Infrastructure.{Columns, Shapes}
  alias Tejente.Knowledge.Shared.Infrastructure.{Codec, PackageTables, Repo}
  alias Tejente.Knowledge.Work.Domain.Work
  alias Tejente.Knowledge.Workflows.Domain.{Phase, WorkflowVersion}

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
  end

  test "NI4 every text column that travels has a closed list of values or is declared free text" do
    text =
      Repo.query!("""
      SELECT 'knowledge.' || table_name, column_name FROM information_schema.columns
      WHERE table_schema = 'knowledge' AND (data_type = 'text' OR udt_name = '_text')
      """).rows
      |> MapSet.new(fn [table, column] -> {table, column} end)

    travelling =
      for %{class: :travels} = table <- PackageTables.tables(),
          column <- table.columns,
          column != "network_id",
          MapSet.member?(text, {table.name, column}),
          into: MapSet.new(),
          do: {table.name, column}

    closed = MapSet.new(Map.keys(Columns.closed()))

    assert MapSet.to_list(MapSet.difference(travelling, MapSet.union(closed, Columns.free()))) ==
             []

    assert MapSet.to_list(MapSet.intersection(closed, Columns.free())) == []
    assert MapSet.subset?(closed, travelling)
  end

  test "NI4 a column with a value that is not of its list is refused" do
    assert Columns.check("knowledge.edges", %{"type" => "uses"}) == :ok
    assert {:error, _} = Columns.check("knowledge.edges", %{"type" => "zz_not_one"})
    assert {:error, _} = Columns.check("knowledge.skills", %{"kind" => "root"})
  end

  defp work(changes) do
    at = DateTime.utc_now()
    base = %{id: "w1", area: "a", title: "t", author: "boss", created_at: at}
    struct!(Work, Map.merge(base, changes))
  end

  defp phase(changes) do
    base = %{name: "plan", responsible: "role:x", closes: "done", work_title: "t"}
    struct!(Phase, Map.merge(base, changes))
  end

  defp check(term, table \\ "knowledge.work_items") do
    line = %{"id" => term.id, "area" => term.area, "state" => to_string(term.state)}
    Shapes.check(table, "data", Codec.encode(term), line)
  end

  test "NI4 the elements of a list, the maps, booleans and integers of a document are of their kind" do
    assert check(work(%{})) == :ok

    for changes <- [
          %{assignees: ["boss"]},
          %{links: [1]},
          %{history: [nil]},
          %{lease_minutes: "60"},
          %{claim: "mine"}
        ] do
      assert {:error, _} = check(work(changes)), inspect(changes)
    end
  end

  test "NI4 a struct inside another is checked as well" do
    version = fn phases ->
      struct!(WorkflowVersion,
        id: "v1",
        area: "a",
        workflow_id: "f1",
        number: 1,
        name: "n",
        author: "boss",
        created_at: DateTime.utc_now(),
        state: :pending,
        phases: phases
      )
    end

    assert check(version.([phase(%{})]), "knowledge.workflow_versions") == :ok

    for phases <- [["plan"], [phase(%{requires_approval: "yes"})]] do
      assert {:error, _} = check(version.(phases), "knowledge.workflow_versions")
    end
  end

  # what the lines name: {collection, line}
  defp dangling(lines) do
    refs =
      Enum.reduce(lines, References.new(), fn {collection, line}, refs ->
        {:ok, refs} = References.add(refs, collection, line)
        refs
      end)

    References.check(refs, MapSet.new(["boss"]))
  end

  test "NI3 a reference inside a document or a column with no table of its own names what is there" do
    link = fn type, id -> %{"$am" => %{"type" => %{"$a" => type}, "id" => id}} end

    work = fn links ->
      {"knowledge.work_items", %{"id" => "w1", "data" => %{"f" => %{"links" => links}}}}
    end

    assert dangling([work.([link.("claim", "c1")]), {"knowledge.claims", %{"id" => "c1"}}]) == :ok

    for lines <- [
          [work.([link.("claim", "c9")])],
          [work.([link.("work", "w9")])],
          [{"knowledge.entity_links", %{"type" => "claim", "target_id" => "c9"}}],
          [{"knowledge.pointer_links", %{"from_type" => "claim", "from_id" => "c9"}}],
          [{"knowledge.handoffs", %{"id" => "h", "sender" => "nobody", "recipient" => "boss"}}],
          [{"knowledge.access_grants", %{"id" => "g", "beneficiary" => "nobody"}}],
          [{"knowledge.disputes", %{"id" => "d", "claim" => nil, "against" => "c9"}}]
        ] do
      assert {:error, _} = dangling(lines), inspect(lines)
    end
  end

  test "NI17 what is refused is said by collection and column, with no identifier of the package" do
    assert {:error, missing} =
             dangling([
               {"knowledge.access_grants", %{"id" => "g", "beneficiary" => "Zoe Secret"}}
             ])

    assert missing =~ "knowledge.access_grants.beneficiary"
    refute missing =~ "Zoe"

    refs = References.new()
    line = %{"id" => "zoe-secret-claim"}
    {:ok, refs} = References.add(refs, "knowledge.claims", line)
    assert {:error, twice} = References.add(refs, "knowledge.claims", line)
    assert twice =~ "knowledge.claims"
    refute twice =~ "zoe"
  end
end
