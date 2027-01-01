defmodule Tejente.Networks.ImportCheckTest do
  # NI3, NI4 (SPRINT-181): the columns of `networks` of a package.
  use Tejente.Networks.Test.DataCase, async: true

  alias Tejente.Networks.Networks.Application.ImportCheck
  alias Tejente.Networks.Shared.Infrastructure.PackageTables

  defp collections(extra) do
    Map.merge(%{"networks.networks" => [%{"id" => "acme", "name" => "Acme"}]}, extra)
  end

  defp run(extra), do: ImportCheck.run(collections(extra), nil)

  test "NI4 every text column that travels is checked or declared free text" do
    text =
      Repo.query!("""
      SELECT 'networks.' || table_name, column_name FROM information_schema.columns
      WHERE table_schema = 'networks' AND (data_type IN ('text', 'character varying') OR udt_name IN ('_text', '_varchar'))
      """).rows
      |> MapSet.new(fn [table, column] -> {table, column} end)

    travelling =
      for %{class: :travels} = table <- PackageTables.tables(),
          column <- table.columns,
          column != "network_id",
          MapSet.member?(text, {table.name, column}),
          into: MapSet.new(),
          do: {table.name, column}

    declared =
      MapSet.union(MapSet.new(Map.keys(ImportCheck.closed())), ImportCheck.elsewhere())

    assert MapSet.to_list(MapSet.difference(travelling, declared)) == []
  end

  test "NI4 a value that is not of its list is refused" do
    assert run(%{}) == :ok

    for {table, line} <- [
          {"roles", %{"id" => "role:x", "state" => "gone"}},
          {"roles", %{"id" => "role:x", "area_scope" => "everything"}},
          {"roles", %{"id" => "role:x", "area_level" => "root"}},
          {"settings", %{"areas" => nil, "default_level" => "zz"}},
          {"settings", %{"default_ttl" => "P9999Y"}}
        ] do
      assert {:error, _} = run(%{("networks." <> table) => [line]}), "#{table} #{inspect(line)}"
    end
  end

  test "NI3 what a history says was done is text, whatever the release that wrote it" do
    histories = %{
      "networks.role_history" => [%{"action" => "area_visibility", "changes" => nil}],
      "networks.role_assignment_history" => [%{"action" => "moved"}],
      "networks.admin_log" => [%{"event" => "member.renamed", "detail" => %{}}]
    }

    assert run(histories) == :ok
  end

  test "NI4 a document of the logs has the shape its readers expect" do
    for {table, line} <- [
          {"admin_log", %{"event" => "member.added", "detail" => "x"}},
          {"admin_log", %{"event" => "member.added", "detail" => [1]}},
          {"admin_log", %{"event" => "member.added"}},
          {"role_history", %{"action" => "created", "changes" => "x"}}
        ] do
      assert {:error, _} = run(%{("networks." <> table) => [line]}), "#{table} #{inspect(line)}"
    end
  end

  defp member(fields) do
    Map.merge(
      %{
        "actor_id" => "ana",
        "name" => nil,
        "email" => nil,
        "kind" => "person",
        "roles" => [],
        "admin" => false
      },
      fields
    )
  end

  defp members(list), do: run(%{"networks.memberships" => list})

  test "NI3 the widest form a writer takes of an e-mail, an actor id, a role id and a name is taken" do
    long = fn prefix -> prefix <> String.duplicate("a", 300 - byte_size(prefix)) end

    for email <- [
          "o'brien@example.com",
          ~s(a"b<c>@example.com),
          String.duplicate("e", 300) <> "@x.es"
        ] do
      assert members([member(%{"email" => email})]) == :ok, email
    end

    assert members([
             member(%{
               "actor_id" => long.("a:_-"),
               "roles" => [long.("role:")],
               "name" => String.duplicate("ñ", 60)
             })
           ]) == :ok
  end

  test "NI12 who joined wins over who waits under the same e-mail or name" do
    joined = member(%{"actor_id" => "bea", "name" => "Bea", "email" => "bea@x.es"})
    same_email = member(%{"actor_id" => "old", "email" => "BEA@x.es", "waiting" => true})
    same_name = member(%{"actor_id" => "older", "name" => "bea", "waiting" => true})

    assert members([same_email, joined, same_name]) == :ok

    # two who joined, two who wait, or a line that does not say: refused as before
    for pair <- [
          [joined, member(%{"actor_id" => "x", "name" => "Bea"})],
          [same_name, %{same_name | "actor_id" => "x"}],
          [joined, member(%{"actor_id" => "x", "email" => "bea@x.es", "waiting" => false})]
        ] do
      assert {:error, _} = members(pair)
    end
  end

  test "NI3 the network has the name a writer takes" do
    assert run(%{
             "networks.networks" => [%{"id" => "acme", "name" => String.duplicate("n", 900)}]
           }) ==
             :ok

    assert {:error, _} = run(%{"networks.networks" => [%{"id" => "acme", "name" => "   "}]})
  end
end
