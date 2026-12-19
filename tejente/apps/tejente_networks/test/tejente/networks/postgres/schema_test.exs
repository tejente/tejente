defmodule Tejente.Networks.Postgres.SchemaTest do
  @moduledoc "B1: the SQL schema of the Networks context."
  use Tejente.Networks.Test.DataCase, async: true

  @moduletag :postgres

  defp primary_key(table) do
    %{rows: rows} =
      Repo.query!(
        """
        SELECT a.attname
        FROM pg_index i
        JOIN pg_attribute a ON a.attrelid = i.indrelid AND a.attnum = ANY (i.indkey)
        WHERE i.indrelid = ('networks.' || $1)::regclass AND i.indisprimary
        ORDER BY array_position(i.indkey::int[], a.attnum::int)
        """,
        [table]
      )

    List.flatten(rows)
  end

  defp insert_network do
    Repo.query!(
      "INSERT INTO networks.networks (id, name, status, inserted_at, updated_at) VALUES ('acme', 'Acme', 'active', now(), now())"
    )
  end

  test "a network is one row per id with a known status" do
    assert primary_key("networks") == ["id"]

    assert_raise Postgrex.Error, ~r/networks_status_check/, fn ->
      Repo.query!(
        "INSERT INTO networks.networks (id, name, status, inserted_at, updated_at) VALUES ('x', 'X', 'gone', now(), now())"
      )
    end
  end

  test "settings are one row per network" do
    assert primary_key("settings") == ["network_id"]
  end

  test "a user has one membership and one actor id per network" do
    assert primary_key("memberships") == ["network_id", "user_id"]
    insert_network()

    insert = fn user ->
      Repo.query!(
        "INSERT INTO networks.memberships (network_id, user_id, actor_id, kind, roles) VALUES ('acme', $1, 'ana', 'person', '{}')",
        [user]
      )
    end

    insert.("u1")

    assert_raise Postgrex.Error, ~r/memberships_network_id_actor_id_index/, fn ->
      insert.("u2")
    end
  end

  test "a membership of an unknown network is rejected" do
    assert_raise Postgrex.Error, ~r/foreign key/, fn ->
      Repo.query!(
        "INSERT INTO networks.memberships (network_id, user_id, actor_id, kind, roles) VALUES ('nope', 'u', 'a', 'person', '{}')"
      )
    end
  end
end
