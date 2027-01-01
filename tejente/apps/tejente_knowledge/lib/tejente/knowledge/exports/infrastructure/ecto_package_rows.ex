defmodule Tejente.Knowledge.Exports.Infrastructure.EctoPackageRows do
  @moduledoc """
  The travelling rows of `knowledge` (`PackageTables`) as lines, all read in one `REPEATABLE READ` read only
  transaction, so that every table is seen as it was at its first query (EX5). Rows are read through a cursor,
  a few at a time, as the app role of the network (Row Level Security).

  A snapshot holds back the vacuum of the database while it lasts, so it has a limit:
  `config :tejente_knowledge, #{inspect(__MODULE__)}, max_seconds: 600`.
  """
  @behaviour Tejente.Knowledge.Exports.Domain.PackageRows

  alias Tejente.Knowledge.ExternalSystems.Infrastructure.Sealed
  alias Tejente.Knowledge.Shared.Infrastructure.{PackageTables, Repo, TenantGuard}
  alias Tejente.Shared.NetworkPackage.Classification

  @max_seconds 600
  @rows_at_once 200

  @impl true
  def collections, do: PackageTables.collections()

  @impl true
  def reduce(scope, acc, fun) do
    network = scope.network_id
    limit = max_seconds() * 1000
    deadline = System.monotonic_time(:millisecond) + limit

    try do
      {:ok, result} =
        Repo.transaction(fn -> read(network, deadline, limit, acc, fun) end, timeout: limit)

      result
    rescue
      error ->
        # the pool takes back the connection of a transaction past its time: whatever fails then is that
        if System.monotonic_time(:millisecond) >= deadline,
          do: {:error, :too_slow},
          else: reraise(error, __STACKTRACE__)
    catch
      :throw, {__MODULE__, reason} -> {:error, reason}
    end
  end

  defp read(network, deadline, limit, acc, fun) do
    Repo.query!("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY")

    Repo.query!(
      "SELECT set_config('app.network_id', $1, true), set_config('role', 'tejente_app', true), " <>
        "set_config('TimeZone', 'UTC', true)",
      [network]
    )

    for(%{class: :travels} = table <- PackageTables.tables(), do: table)
    |> Enum.reduce_while({:ok, acc}, fn table, {:ok, acc} ->
      check_time!(deadline)

      case fun.(table.name, lines(table, network, deadline, limit), acc) do
        {:ok, acc} -> {:cont, {:ok, acc}}
        error -> {:halt, error}
      end
    end)
  end

  defp lines(table, network, deadline, limit) do
    sql = query(table)
    TenantGuard.check_sql!(sql)

    Repo
    # the first block of a large table waits for its ordering: the limit of the read, not that of a query
    |> Ecto.Adapters.SQL.stream(sql, [network], max_rows: @rows_at_once, timeout: limit)
    |> Stream.flat_map(fn %{rows: rows} ->
      check_time!(deadline)
      rows
    end)
    |> Stream.map(fn [line | extra] -> line(table, network, line, extra) end)
  end

  defp check_time!(deadline) do
    if System.monotonic_time(:millisecond) >= deadline, do: throw({__MODULE__, :too_slow})
  end

  @doc false
  def query(table) do
    fields = Enum.map_join(table.columns, ", ", &"'#{&1}', #{column(table.name, &1)}")
    extra = table.carried_as |> Map.keys() |> Enum.map(&(", " <> column(table.name, &1)))
    order = Enum.map_join(table.order, ", ", &quoted/1)

    "SELECT jsonb_build_object(#{fields})#{extra} FROM #{table.name} " <>
      "WHERE network_id = $1 ORDER BY #{order}"
  end

  defp quoted(column), do: ~s("#{column}")

  # A system that came in with an import and waits to be confirmed (ADR-158) keeps its address in the values
  # that wait: it travels on as the one it had.
  defp column("knowledge.external_systems", "confirmed_areas"),
    do: "CASE WHEN waits_confirmation THEN draft_areas ELSE confirmed_areas END"

  defp column("knowledge.external_systems", "confirmed_sealed"),
    do: "CASE WHEN waits_confirmation THEN draft_sealed ELSE confirmed_sealed END"

  defp column(_table, column), do: quoted(column)

  # A row that is not as the classification was written for ends the export: what cannot be found cannot be
  # said to be left out.
  defp line(table, network, line, extra) do
    line
    |> redacted(table)
    |> carried(table, network, Enum.zip(Map.keys(table.carried_as), extra))
  rescue
    _ in [ArgumentError, KeyError, MatchError, FunctionClauseError] ->
      throw({__MODULE__, {:bad_row, table.name, row(table, line)}})
  end

  defp row(table, line),
    do: line["id"] || Enum.map_join(table.order, " ", &to_string(line[&1]))

  defp redacted(line, table) do
    Enum.reduce(Map.keys(table.redacted), line, fn column, line ->
      Map.update!(line, column, &Classification.redact(table, column, &1))
    end)
  end

  defp carried(line, table, network, values) do
    Enum.reduce(values, line, fn {column, value}, line ->
      {field, _reason} = table.carried_as[column]
      carry(line, {table.name, column}, field, network, value)
    end)
  end

  # Only the address of the system in use travels, readable; its signing secret stays. One never confirmed has
  # no address.
  defp carry(
         line,
         {"knowledge.external_systems", "confirmed_sealed"},
         _field,
         _network,
         nil
       ),
       do: line

  defp carry(line, {"knowledge.external_systems", "confirmed_sealed"}, field, network, sealed) do
    url =
      Enum.find_value(
        ~w(confirmed draft),
        &Sealed.open("#{network}|#{line["id"]}|#{&1}", sealed).url
      )

    if is_nil(url), do: raise(ArgumentError, "the address cannot be read")
    Map.put(line, field, url)
  end

  defp max_seconds,
    do: Application.get_env(:tejente_knowledge, __MODULE__, [])[:max_seconds] || @max_seconds
end
