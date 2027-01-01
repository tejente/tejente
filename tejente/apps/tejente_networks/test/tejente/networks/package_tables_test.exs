defmodule Tejente.Networks.PackageTablesTest do
  use Tejente.Networks.Test.DataCase, async: true

  alias Tejente.Networks.Shared.Infrastructure.PackageTables
  alias Tejente.Shared.NetworkPackage.Classification

  defp rows(sql), do: Repo.query!(sql).rows

  defp columns do
    rows("""
    SELECT table_name, column_name FROM information_schema.columns
    WHERE table_schema = 'networks' ORDER BY table_name, ordinal_position
    """)
    |> Enum.group_by(fn [table, _] -> "networks." <> table end, fn [_, column] -> column end)
  end

  defp table(name), do: Enum.find(PackageTables.tables(), &(&1.name == "networks." <> name))
  defp travelling, do: Enum.filter(PackageTables.tables(), &(&1.class == :travels))

  test "NP3 every table of the schema and every column of the ones that travel has a class" do
    assert Classification.gaps(PackageTables.tables(), columns()) == []
  end

  test "NP3 a table added to the schema, or a column added to one that travels, is a gap" do
    schema =
      columns()
      |> Map.put("networks.new_table", ["network_id"])
      |> Map.update!("networks.settings", &(&1 ++ ["new_column"]))

    assert Classification.gaps(PackageTables.tables(), schema) == [
             {:unclassified_table, "networks.new_table"},
             {:unclassified_column, "networks.settings", "new_column"}
           ]
  end

  test "NP3 invitations, mail, AI keys and credit, expiry, registration and the outbox are left out" do
    for name <-
          ~w(invitations mail_settings ai_keys network_ai_credits network_expiries registration
                   domain_events event_deliveries) do
      assert table(name).class == :left_out, name
    end
  end

  test "NP3 a member travels as a member of the network, with an e-mail and no account" do
    members = table("memberships")

    assert Enum.sort(members.columns) ==
             ~w(actor_id admin kind name network_id role_reason role_until roles)

    assert Map.has_key?(members.added, "email")
    assert Map.has_key?(members.left_out, "user_id")
  end

  test "NP3 what of a network is of this instance does not travel" do
    assert Map.keys(table("networks").left_out) |> Enum.sort() ==
             ~w(importing_job opened_by origin own_ai_key_required status)

    assert Map.keys(table("settings").left_out) |> Enum.sort() ==
             ~w(encryption_key_ref llm quotas vault_prefix)
  end

  test "NP3 no secret, token or sequence number of the instance travels" do
    numbered =
      for [table, column] <-
            rows("""
            SELECT table_name, column_name FROM information_schema.columns
            WHERE table_schema = 'networks'
              AND (is_identity = 'YES' OR column_default LIKE 'nextval%' OR data_type = 'bytea')
            """),
          do: {"networks." <> table, column}

    for table <- travelling(), column <- table.columns do
      refute {table.name, column} in numbered
      refute column =~ ~r/secret|token|hash|sealed|password|user_id|key_ref/
    end
  end
end
