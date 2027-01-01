defmodule Tejente.Networks.Networks.Infrastructure.EctoPackageRows do
  @moduledoc """
  The travelling rows of `networks` (`PackageTables`), read in one `REPEATABLE READ` read only transaction:
  they are small (members, areas, roles and their histories), so they are read whole.
  """
  @behaviour Tejente.Networks.Networks.Domain.PackageRows

  alias Tejente.Networks.Shared.Infrastructure.{PackageTables, Repo}
  alias Tejente.Shared.NetworkPackage.Classification

  @impl true
  def collections, do: Classification.collections(PackageTables.tables())

  @impl true
  def read(network) do
    {:ok, read} =
      Repo.transaction(fn ->
        Repo.query!("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY")
        Repo.query!("SELECT set_config('TimeZone', 'UTC', true)")

        %{
          collections:
            for(
              %{class: :travels} = table <- PackageTables.tables(),
              do: {table.name, lines(table, network)}
            ),
          accounts: accounts(network),
          awaiting_emails: awaiting_emails(network)
        }
      end)

    read
  end

  defp lines(table, network) do
    fields = Enum.map_join(table.columns, ", ", &~s('#{&1}', "#{&1}"))
    order = Enum.map_join(table.order, ", ", &~s("#{&1}"))
    # the table of the networks is keyed by its own id
    key = if table.name == "networks.networks", do: "id", else: "network_id"

    %{rows: rows} =
      Repo.query!(
        "SELECT jsonb_build_object(#{fields})#{marks(table.name)} FROM #{from(table.name)} " <>
          "WHERE #{key} = $1 " <>
          "ORDER BY #{order}",
        [network]
      )

    Enum.map(rows, fn [line] ->
      Enum.reduce(Map.keys(table.redacted), line, fn column, line ->
        Map.update!(line, column, &Classification.redact(table, column, &1))
      end)
    end)
  end

  # who waits since an import is a member of the network (ADR-158); who joined is read as one already
  defp from("networks.memberships") do
    columns = "network_id, actor_id, name, kind, roles, role_until, role_reason, admin"

    "(SELECT #{columns}, false AS waiting FROM networks.memberships UNION ALL " <>
      "SELECT #{columns}, true FROM networks.awaiting_members a WHERE NOT EXISTS " <>
      "(SELECT 1 FROM networks.memberships m " <>
      "WHERE m.network_id = a.network_id AND m.actor_id = a.actor_id)) AS members"
  end

  defp from(table), do: table

  # a line of who has not joined says so (NI11)
  defp marks("networks.memberships"),
    do: ~s( || CASE WHEN waiting THEN '{"waiting": true}'::jsonb ELSE '{}'::jsonb END)

  defp marks(_table), do: ""

  defp awaiting_emails(network) do
    %{rows: rows} =
      Repo.query!(
        "SELECT actor_id, email FROM networks.awaiting_members " <>
          "WHERE network_id = $1 AND email IS NOT NULL",
        [network]
      )

    Map.new(rows, fn [actor, email] -> {actor, email} end)
  end

  defp accounts(network) do
    %{rows: rows} =
      Repo.query!(
        "SELECT actor_id, user_id::text FROM networks.memberships " <>
          "WHERE network_id = $1 AND user_id IS NOT NULL",
        [network]
      )

    Map.new(rows, fn [actor, user] -> {actor, user} end)
  end
end
