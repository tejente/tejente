defmodule Tejente.Shared.NetworkPackage.LinesTest do
  # NI3 (SPRINT-181): which fields of a line are identifiers, and so cannot be taken for markup.
  use ExUnit.Case, async: true

  alias Tejente.Shared.NetworkPackage.{Lines, Table}

  defp table(name, columns),
    do: %Table{name: name, class: :travels, reason: "a table of the test", columns: columns}

  defp check(table, line), do: Lines.check(table, Map.put(line, "network_id", "acme"), "acme")

  @chosen ~s(<req "a"> 'b' `c`) <> String.duplicate("é", 200)

  test "NI3 what a caller chooses to name a request, an event or a note is free text" do
    for {name, column} <- [
          {"networks.role_history", "request_id"},
          {"networks.role_assignment_history", "request_id"},
          {"networks.admin_log", "source_id"},
          {"knowledge.entities", "external_id"},
          {"knowledge.work_notes", "id"}
        ] do
      assert check(table(name, ["network_id", column]), %{column => @chosen}) == :ok, name
    end
  end

  test "NI3 what Tejente names is an identifier" do
    for {name, column} <- [
          {"knowledge.claims", "id"},
          {"knowledge.work_notes", "work_id"},
          {"knowledge.handoffs", "recipient"},
          {"knowledge.claims", "area"}
        ],
        value <- [@chosen, "a<b", %{"a" => 1}] do
      assert {:error, _} = check(table(name, ["network_id", column]), %{column => value}), name
    end
  end

  test "NI3 a free one is still a text" do
    notes = table("knowledge.work_notes", ["network_id", "id"])
    assert {:error, _} = check(notes, %{"id" => %{"a" => 1}})
  end
end
