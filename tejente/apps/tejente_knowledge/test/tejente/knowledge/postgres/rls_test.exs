defmodule Tejente.Knowledge.Postgres.RlsTest do
  @moduledoc """
  B3, ADR-031: the second and third barriers between networks: the query guard
  (`Repo.prepare_query/3` for Ecto queries, a check on the SQL of the adapters)
  and Row Level Security.
  """
  use ExUnit.Case, async: true

  import Ecto.Query, only: [from: 2]

  alias Ecto.Adapters.SQL.Sandbox
  alias Tejente.Knowledge.Shared.Infrastructure.{Repo, Sql, TenantGuard}

  @moduletag :postgres

  setup do
    :ok = Sandbox.checkout(Repo)
  end

  describe "the query guard" do
    test "TN8 raises on a tenant query without a network_id filter" do
      assert_raise TenantGuard.MissingNetworkError, ~r/claims/, fn ->
        Repo.all(from(c in "claims", prefix: "knowledge", select: c.id))
      end
    end

    test "TN8 lets a query filtered by network_id through" do
      network = "no-such-network"

      assert Repo.all(
               from(c in "claims",
                 prefix: "knowledge",
                 where: c.network_id == ^network,
                 select: c.id
               )
             ) == []
    end

    test "TN8 raises when a joined tenant table is not filtered by network" do
      network = "no-such-network"

      query =
        from(c in "claims",
          prefix: "knowledge",
          join: g in "gaps",
          prefix: "knowledge",
          on: g.id == c.id,
          where: c.network_id == ^network,
          select: c.id
        )

      assert_raise TenantGuard.MissingNetworkError, ~r/gaps/, fn -> Repo.all(query) end

      joined =
        from(c in "claims",
          prefix: "knowledge",
          join: g in "gaps",
          prefix: "knowledge",
          on: g.id == c.id and g.network_id == c.network_id,
          where: c.network_id == ^network,
          select: c.id
        )

      assert Repo.all(joined) == []
    end

    test "TN8 lets an explicit instance query through, and ignores tables that are not tenants'" do
      claims = from(c in "claims", prefix: "knowledge", select: c.id)
      assert is_list(Repo.all(claims, skip_network_guard: true))
      assert is_list(Repo.all(from(e in "domain_events", prefix: "knowledge", select: e.id)))
    end

    test "TN8 raises on the SQL of an adapter that does not mention network_id" do
      assert_raise TenantGuard.MissingNetworkError, ~r/claims/, fn ->
        Sql.rows("SELECT data FROM knowledge.claims WHERE id = $2", ["no-such-network", "claim_1"])
      end

      assert Sql.rows("SELECT data FROM knowledge.claims WHERE network_id = $1", [
               "no-such-network"
             ]) == []

      assert is_list(Sql.instance_rows("SELECT DISTINCT model FROM knowledge.vector_index", []))
    end
  end

  describe "Row Level Security" do
    defp seed! do
      for {network, id} <- [{"rls-a", "c1"}, {"rls-b", "c2"}] do
        Repo.query!(
          "INSERT INTO knowledge.claims (network_id, id, area, state, source_location, data) VALUES ($1, $2, 'x', 'active', 's', '{}')",
          [network, id]
        )
      end
    end

    defp visible do
      sql = "SELECT id FROM knowledge.claims WHERE network_id IN ('rls-a', 'rls-b') ORDER BY id"
      sql |> Repo.query!() |> Map.fetch!(:rows) |> List.flatten()
    end

    test "TN8 the app role sees no row until a network is set, and then only that network's" do
      seed!()
      assert visible() == ["c1", "c2"]

      Repo.query!("SET LOCAL ROLE tejente_app")
      assert visible() == []

      Repo.query!("SELECT set_config('app.network_id', 'rls-a', true)")
      assert visible() == ["c1"]
      Repo.query!("SELECT set_config('app.network_id', 'rls-b', true)")
      assert visible() == ["c2"]
    end

    test "TN8 the app role cannot write a row of another network" do
      Repo.query!("SET LOCAL ROLE tejente_app")
      Repo.query!("SELECT set_config('app.network_id', 'rls-a', true)")

      assert_raise Postgrex.Error, ~r/row-level security/, fn ->
        Repo.query!(
          "INSERT INTO knowledge.claims (network_id, id, area, state, source_location, data) VALUES ('rls-b', 'c9', 'x', 'active', 's', '{}')"
        )
      end
    end

    test "TN8 the adapters run as the app role: a query that forgets its filter still stays in its network" do
      seed!()

      rows =
        Sql.rows("SELECT id FROM knowledge.claims WHERE network_id = $1 OR network_id <> $1", [
          "rls-a"
        ])

      assert rows |> List.flatten() |> Enum.filter(&(&1 in ["c1", "c2"])) == ["c1"]
    end

    test "TN8 every tenant table forces RLS with a policy, and the app role cannot bypass it" do
      %{rows: tables} =
        Repo.query!(
          """
          SELECT c.relname, c.relrowsecurity, c.relforcerowsecurity,
                 (SELECT count(*) FROM pg_policies p WHERE p.schemaname = 'knowledge' AND p.tablename = c.relname)
          FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
          WHERE n.nspname = 'knowledge' AND c.relname = ANY($1) ORDER BY c.relname
          """,
          [TenantGuard.tables()]
        )

      assert Enum.map(tables, &hd/1) == Enum.sort(TenantGuard.tables())

      for [name, enabled, forced, policies] <- tables,
          do: assert({name, enabled, forced, policies >= 1} == {name, true, true, true})

      assert Repo.query!(
               "SELECT rolsuper, rolbypassrls FROM pg_roles WHERE rolname = 'tejente_app'"
             ).rows ==
               [[false, false]]
    end
  end
end
