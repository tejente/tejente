defmodule Tejente.Knowledge.Imports.Infrastructure.EctoImportData do
  @moduledoc """
  The import of the rows of a network (ADR-158). The columns come from `PackageTables`, never from the package;
  the network is the scope's, set here on every row. Each write holds the row of the network's status that says
  which import, and which server of it, may write (NI9).
  """
  @behaviour Tejente.Knowledge.Imports.Domain.ImportData

  alias Tejente.Knowledge.ExternalSystems.Domain.{Address, ExternalSystem, Signature}
  alias Tejente.Knowledge.ExternalSystems.Infrastructure.Sealed
  alias Tejente.Knowledge.Imports.Domain.Fence
  alias Tejente.Knowledge.Imports.Infrastructure.{Columns, Shapes}
  alias Tejente.Knowledge.Shared.Infrastructure.{Codec, EctoUnitOfWork, PackageTables, Repo, Sql}
  alias Tejente.Knowledge.Shared.Infrastructure.TenantGuard
  alias Tejente.Knowledge.Skills.Domain.SkillVersion
  alias Tejente.Knowledge.Work.Domain.Work
  alias Tejente.Shared.NetworkPackage.Lines

  # as long as the purge of a large network may take
  @timeout 600_000

  @impl true
  def collections, do: Enum.map(travelling(), & &1.name)

  defp travelling, do: for(%{class: :travels} = table <- PackageTables.tables(), do: table)

  defp table!(name), do: Enum.find(travelling(), &(&1.name == name))

  # -- the check ---------------------------------------------------------------

  @impl true
  def check(network, collection, lines) do
    table = table!(collection)
    # asked of the database once, not for each row
    required = Enum.filter(required_columns(table.name), &(&1 in table.columns))

    with :ok <- each(lines, &Lines.check(table, &1, network)),
         :ok <- each(lines, &documents(table, &1)),
         :ok <- each(lines, &required(table, &1, required)),
         :ok <- each(lines, &Columns.check(table.name, &1)),
         :ok <- each(lines, &own_rules(table.name, &1)),
         do: types(table, lines)
  end

  defp each(lines, check) do
    Enum.reduce_while(lines, :ok, fn line, :ok ->
      case check.(line) do
        :ok -> {:cont, :ok}
        {:error, why} -> {:halt, {:error, why}}
      end
    end)
  end

  defp documents(table, line) do
    Enum.reduce_while(Shapes.columns(table.name), :ok, fn column, :ok ->
      case Shapes.check(table.name, column, line[column], line) do
        :ok -> {:cont, :ok}
        {:error, why} -> {:halt, {:error, "the #{column} of a row of #{table.name} #{why}"}}
      end
    end)
  end

  defp required(table, line, columns) do
    case Enum.find(columns, &is_nil(line[&1])) do
      nil -> :ok
      column -> {:error, "a row of #{table.name} has no #{column}"}
    end
  end

  defp required_columns("knowledge." <> table) do
    sql = """
    SELECT column_name FROM information_schema.columns
    WHERE table_schema = 'knowledge' AND table_name = $1 AND is_nullable = 'NO'
      AND column_default IS NULL AND is_identity = 'NO' AND column_name <> 'network_id'
    """

    Repo.query!(sql, [table]).rows |> List.flatten()
  end

  defp own_rules("knowledge.external_systems", line) do
    with {:ok, _} <- ExternalSystem.name(line["name"]),
         true <- is_nil(line["address"]) or match?({:ok, _}, Address.parse(line["address"])) do
      :ok
    else
      _ -> {:error, "an external system has a name or an address that is not one"}
    end
  end

  defp own_rules("knowledge.skill_versions", %{"data" => %{"f" => %{"version" => version}}}) do
    case SkillVersion.parse(version) do
      {:ok, _} -> :ok
      _ -> {:error, "a version of a skill is not a semantic version"}
    end
  end

  defp own_rules(_table, _line), do: :ok

  # what Postgres makes of each value, asked before anything is written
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

  # -- the fence ---------------------------------------------------------------

  @impl true
  def reserve(scope, %Fence{} = fence) do
    network = scope.network_id

    EctoUnitOfWork.whatever_status(scope, fn _tx ->
      %{num_rows: taken} =
        Repo.query!(
          """
          INSERT INTO knowledge.network_status (network_id, status, importing_job, importing_epoch, updated_at)
          VALUES ($1, 'suspended', $2, $3, now())
          ON CONFLICT (network_id) DO NOTHING
          """,
          [network, fence.job, fence.epoch]
        )

      cond do
        taken == 0 ->
          :taken

        rows?(network) ->
          Repo.query!("DELETE FROM knowledge.network_status WHERE network_id = $1", [network])
          :taken

        true ->
          :ok
      end
    end)
  end

  defp rows?(network) do
    TenantGuard.purged_tables()
    |> Enum.map_join(" OR ", &"EXISTS (SELECT 1 FROM knowledge.#{&1} WHERE network_id = $1)")
    |> then(&Repo.query!("SELECT #{&1}", [network]).rows)
    |> then(&(&1 == [[true]]))
  end

  # Runs `fun` while the row of the import is locked and this server, or an earlier one of it, holds it.
  defp fenced(scope, fence, lock, fun) do
    {:ok, result} = Repo.transaction(fn -> locked(scope, fence, lock, fun) end, timeout: @timeout)
    result
  end

  defp locked(scope, fence, lock, fun) do
    Sql.unit_of_work(scope.network_id, :any, fn ->
      sql =
        "SELECT importing_epoch, status FROM knowledge.network_status " <>
          "WHERE network_id = $1 AND importing_job = $2 AND importing_epoch <= $3 " <> lock

      case Repo.query!(sql, [scope.network_id, fence.job, fence.epoch]).rows do
        [[epoch, status]] -> fun.(epoch, status)
        [] -> :lost
      end
    end)
  end

  # what writes: only the present holder, and nothing once somebody else deleted the network
  defp writing(scope, fence, lock, fun) do
    fenced(scope, fence, lock, fn
      _epoch, "deleted" -> :deleted
      epoch, _status when epoch == fence.epoch -> fun.()
      _epoch, _status -> :lost
    end)
  end

  @impl true
  def held(scope, fence), do: writing(scope, fence, "FOR SHARE", fn -> :ok end)

  # Takes over a fence with an older epoch: whoever held it writes nothing more.
  @impl true
  def take(scope, fence) do
    fenced(scope, fence, "FOR UPDATE", fn _epoch, _status -> mark(scope, fence) end)
  end

  defp mark(scope, fence) do
    Repo.query!(
      "UPDATE knowledge.network_status SET importing_epoch = $2, updated_at = now() WHERE network_id = $1",
      [scope.network_id, fence.epoch]
    )

    :ok
  end

  # -- the opening -------------------------------------------------------------

  @impl true
  def open(scope, fence, counts, activate) do
    writing(scope, fence, "FOR UPDATE", fn ->
      if whole?(scope, counts), do: activated(scope, activate.()), else: :incomplete
    end)
  end

  defp whole?(scope, counts) do
    Enum.all?(travelling(), fn %{name: name} ->
      [[written]] =
        Repo.query!("SELECT count(*) FROM #{name} WHERE network_id = $1", [scope.network_id]).rows

      written == Map.get(counts, name, 0)
    end)
  end

  defp activated(scope, result) do
    if is_tuple(result) and elem(result, 0) == :ok do
      Repo.query!(
        "UPDATE knowledge.network_status SET status = 'active', importing_job = NULL, " <>
          "importing_epoch = NULL, updated_at = now() WHERE network_id = $1",
        [scope.network_id]
      )
    end

    result
  end

  @impl true
  def opened(scope, job) do
    EctoUnitOfWork.whatever_status(scope, fn _tx ->
      Repo.query!(
        "UPDATE knowledge.network_status SET status = 'active', importing_job = NULL, " <>
          "importing_epoch = NULL, updated_at = now() " <>
          "WHERE network_id = $1 AND importing_job = $2 AND status = 'suspended'",
        [scope.network_id, job]
      )

      :ok
    end)
  end

  # -- the rows ----------------------------------------------------------------

  @impl true
  def insert(scope, fence, collection, lines, agents) do
    table = table!(collection)
    lines = Enum.map(lines, &taken(collection, Shapes.answered(table.name, &1), agents))
    {columns, rows} = rows(table, scope.network_id, lines)
    quoted = Enum.map_join(columns, ", ", &~s("#{&1}"))

    writing(scope, fence, "FOR SHARE", fn ->
      # the order of the lines is that of the sequences the rows are numbered by again
      Repo.query!(
        "INSERT INTO #{table.name} (#{quoted}) " <>
          "SELECT #{quoted} FROM jsonb_populate_recordset(NULL::#{table.name}, $1::jsonb) " <>
          "WHERE $2::text IS NOT NULL",
        [rows, scope.network_id],
        log: false
      )

      :ok
    end)
  end

  # NI7: what was pending or running would run here and spend the AI credit of this network
  defp taken("knowledge.import_jobs", %{"status" => status} = line, _agents)
       when status in ["pending", "running"] do
    job = Codec.decode(line["data"])
    ended = %{job | status: :failed, error: "not resumed: the network was imported"}
    %{line | "status" => "failed", "data" => Codec.encode(ended)}
  end

  # NI7: the agents and keys that held a work are not here
  defp taken("knowledge.work_items", line, agents) do
    work = Codec.decode(line["data"])

    {held, assignees} =
      Enum.split_with(
        work.assignees,
        &(Map.get(&1, :via_role) == true and MapSet.member?(agents, &1.id))
      )

    assignees = Enum.map(assignees, &Map.delete(&1, :agent))
    work = %{work | assignees: assignees, claim: nil}

    work =
      if held != [] and assignees == [] and work.state == :in_progress,
        do: %{work | state: :open},
        else: work

    %{
      line
      | "data" => Codec.encode_without(work, Work.detached_fields()),
        "state" => Atom.to_string(work.state)
    }
  end

  defp taken(_collection, line, _agents), do: line

  defp rows(%{name: "knowledge.external_systems"} = table, network, lines) do
    columns =
      Enum.uniq(table.columns ++ ~w(network_id draft_sealed draft_areas waits_confirmation tests))

    {columns, Enum.map(lines, &system_row(&1, network))}
  end

  defp rows(table, network, lines) do
    columns = Enum.uniq(table.columns ++ ["network_id"])
    {columns, Enum.map(lines, &Map.put(Map.take(&1, table.columns), "network_id", network))}
  end

  # XS3: a system comes with its address and a new secret, to be confirmed with a PIN and a test of this
  # instance; nothing is queued for it before (`DeliveryStore.enqueue` asks for a confirmed address).
  defp system_row(line, network) do
    row =
      line
      |> Map.take(~w(id name disabled created_by created_at))
      |> Map.merge(%{"network_id" => network, "tests" => [], "confirmed_areas" => nil})

    case line["address"] do
      nil ->
        Map.merge(row, %{
          "draft_sealed" => nil,
          "draft_areas" => nil,
          "waits_confirmation" => false
        })

      address ->
        sealed =
          Sealed.seal("#{network}|#{line["id"]}|draft", %{
            url: address,
            secret: Signature.new_secret()
          })

        Map.merge(row, %{
          "draft_sealed" => "\\x" <> Base.encode16(sealed, case: :lower),
          "draft_areas" => line["confirmed_areas"],
          "waits_confirmation" => true
        })
    end
  end

  # -- the end -----------------------------------------------------------------

  @impl true
  def destroy(scope, fence, rows, contents) do
    # one purge of an id at a time: the id is freed only at the end of one, so no other import can have it while
    # a server that has just lost its lease is still removing what is under it
    alone(scope.network_id, fn -> purge(scope, fence, rows, contents) end)
  end

  defp purge(scope, fence, rows, contents) do
    with :ok <- holder(scope, fence, fn -> rows.() end),
         :ok <- holder(scope, fence, fn -> :ok end),
         # outside any transaction: the row of the status still keeps the id
         :ok <- contents.() do
      holder(scope, fence, fn -> forget(scope) end)
    end
  end

  # a lock of the session, not of a transaction, on one connection kept for the whole of `fun`
  defp alone(network, fun) do
    key = "network-import-purge:" <> network

    Repo.checkout(
      fn ->
        Repo.query!("SELECT pg_advisory_lock(hashtextextended($1, 0))", [key], timeout: @timeout)

        try do
          fun.()
        after
          Repo.query!("SELECT pg_advisory_unlock(hashtextextended($1, 0))", [key])
        end
      end,
      timeout: @timeout
    )
  end

  # a purge goes on whatever the status says, for who holds the fence now
  defp holder(scope, fence, fun) do
    fenced(scope, fence, "FOR UPDATE", fn
      epoch, _status when epoch == fence.epoch -> fun.()
      _epoch, _status -> :lost
    end)
  end

  defp forget(scope) do
    Repo.query!("DELETE FROM knowledge.network_status WHERE network_id = $1", [scope.network_id])
    :ok
  end

  @impl true
  def set_indexing(scope, state) do
    Repo.query!("UPDATE knowledge.network_status SET indexing = $2 WHERE network_id = $1", [
      scope.network_id,
      state
    ])

    :ok
  end
end
