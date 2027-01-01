defmodule Tejente.Networks.Networks.Infrastructure.EctoImportRows do
  @moduledoc """
  The rows of `networks` of a package, checked and written (ADR-158). The columns come from `PackageTables`,
  never from the package, and the network is the one the import took.
  """
  @behaviour Tejente.Networks.Networks.Domain.ImportRows

  alias Tejente.Networks.Shared.Infrastructure.{PackageTables, Repo}
  alias Tejente.Shared.NetworkPackage.{Classification, Lines}

  # written by `write/2`, in this order; the network, the members and those who wait go apart
  @written ~w(networks.settings networks.roles networks.role_area_levels networks.area_visibility
              networks.role_history networks.role_assignment_history networks.admin_log
              networks.reserved_actors)

  @impl true
  def collections, do: Classification.collections(PackageTables.tables())

  defp table!(name), do: Enum.find(PackageTables.tables(), &(&1.name == name))

  @impl true
  def check(network, collections) do
    Enum.reduce_while(collections, :ok, fn {name, lines}, :ok ->
      case table(table!(name), lines, network) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  defp table(table, lines, network) do
    with :ok <- each(lines, &Lines.check(table, &1, network)),
         :ok <- each(lines, &required(table, &1)),
         do: types(table, lines)
  end

  defp each(lines, check) do
    Enum.reduce_while(lines, :ok, fn line, :ok ->
      case check.(line) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  defp required(%{name: "networks." <> name} = table, line) do
    sql = """
    SELECT column_name FROM information_schema.columns
    WHERE table_schema = 'networks' AND table_name = $1 AND is_nullable = 'NO' AND column_default IS NULL
    """

    required = Repo.query!(sql, [name]).rows |> List.flatten()

    case Enum.find(required, &(&1 in table.columns and &1 != "network_id" and is_nil(line[&1]))) do
      nil -> :ok
      column -> {:error, "a row of #{table.name} has no #{column}"}
    end
  end

  defp types(table, lines) do
    Repo.query!(
      "SELECT count(r.*) FROM jsonb_populate_recordset(NULL::#{table.name}, $1::jsonb) r",
      [Enum.map(lines, &Map.take(&1, table.columns))],
      log: false
    )

    :ok
  rescue
    error in Postgrex.Error ->
      {:error, "a row of #{table.name} has a value of another type (#{error.postgres[:code]})"}
  end

  @impl true
  def write(network, collections) do
    Enum.each(@written, fn name ->
      lines = Map.get(collections, name, [])
      table = table!(name)

      {columns, lines} =
        if name == "networks.settings",
          do: {table.columns ++ ["vault_prefix"], Enum.map(lines, &settings(&1, network))},
          else: {table.columns, lines}

      insert(name, Enum.uniq(["network_id" | columns]), network, lines)
    end)
  end

  # left out of the package: they are those of a network of this instance
  defp settings(line, network), do: Map.put(line, "vault_prefix", network)

  @impl true
  def await(network, members) do
    members =
      Enum.map(members, fn m ->
        %{
          "actor_id" => m["actor_id"],
          "name" => m["name"],
          "kind" => m["kind"],
          "roles" => m["roles"] || [],
          "role_until" => m["role_until"] || %{},
          "role_reason" => m["role_reason"] || %{},
          "admin" => m["admin"] == true,
          "email" => m["email"]
        }
      end)

    columns = ~w(network_id actor_id name kind roles role_until role_reason admin email)
    insert("networks.awaiting_members", columns, network, members)
  end

  defp insert(_table, _columns, _network, []), do: :ok

  defp insert(table, columns, network, lines) do
    quoted = Enum.map_join(columns, ", ", &~s("#{&1}"))
    lines = Enum.map(lines, &(&1 |> Map.take(columns) |> Map.put("network_id", network)))

    lines
    |> Enum.chunk_every(1000)
    |> Enum.each(fn chunk ->
      Repo.query!(
        "INSERT INTO #{table} (#{quoted}) " <>
          "SELECT #{quoted} FROM jsonb_populate_recordset(NULL::#{table}, $1::jsonb)",
        [chunk],
        log: false
      )
    end)
  end
end
