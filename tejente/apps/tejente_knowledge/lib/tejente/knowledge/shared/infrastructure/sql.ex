defmodule Tejente.Knowledge.Shared.Infrastructure.Sql do
  @moduledoc """
  Small helpers of the Ecto adapters. The adapters write plain SQL: the objects live whole in `data` (see
  `Codec`) and the other columns only filter. Every query carries the network of its scope or transaction as
  `$1` (ADR-031).
  """
  alias Tejente.Knowledge.Shared.Domain.{DomainError, Tx}
  alias Tejente.Knowledge.Shared.Infrastructure.{Codec, Repo, SystemClock, TenantGuard}

  @flag {__MODULE__, :network}
  @network_lock "pg_advisory_xact_lock%(hashtextextended('network:' || $1, 0))::text"
  @lock_shared String.replace(@network_lock, "%", "_shared")
  @lock_exclusive String.replace(@network_lock, "%", "")

  @doc """
  Rows of a query (lists of columns). The network is the first parameter of
  every adapter query. It runs as the app role with `app.network_id` set, so
  Row Level Security holds even if the SQL forgot its filter (ADR-031).
  """
  @spec rows(String.t(), list()) :: [list()]
  def rows(sql, params), do: run_as(sql, params, & &1.rows)

  # Keep reading the HNSW index until enough rows pass the network, area and kind filters (pgvector >= 0.8).
  @full_scan "SET LOCAL hnsw.iterative_scan = strict_order"

  @doc """
  `rows/2` of a search by distance through the HNSW index: with filters it never comes back short (TN9).
  The setting goes in the transaction of the search and not in the connection, which a pooler in
  transaction mode may change between two of them (ADR-075).
  """
  @spec nearest_rows(String.t(), list()) :: [list()]
  def nearest_rows(sql, [network | _] = params) when is_binary(network) do
    TenantGuard.check_sql!(sql)

    in_network(network, :any, fn ->
      Repo.query!(@full_scan)
      Repo.query!(sql, params).rows
    end)
  end

  @doc "Number of rows a statement touched."
  @spec run(String.t(), list()) :: non_neg_integer()
  def run(sql, params), do: run_as(sql, params, & &1.num_rows)

  @doc "A query of the instance itself, across networks (the startup check of the embedding model)."
  @spec instance_rows(String.t(), list()) :: [list()]
  def instance_rows(sql, params) do
    {:ok, rows} =
      Repo.transaction(fn ->
        Repo.query!(
          "SELECT set_config('app.instance', 'on', true), set_config('role', 'tejente_app', true)"
        )

        rows = Repo.query!(sql, params).rows
        leave!()
        rows
      end)

    rows
  end

  @doc """
  A statement of the instance itself, across networks (or without one): budgets and the AI usage
  report. Runs as the app role with `app.instance = 'on'`, which the instance policies allow. `network` is
  the one a row is written for: refused when it is deleted (TN13).
  """
  @spec instance_run(String.t(), list(), String.t() | nil) :: non_neg_integer()
  def instance_run(sql, params, network \\ nil) do
    {:ok, result} =
      Repo.transaction(fn ->
        if network, do: Repo.query!("SELECT #{@lock_shared}", [network])

        Repo.query!(
          "SELECT set_config('app.instance', 'on', true), set_config('role', 'tejente_app', true)"
        )

        if network, do: refuse_deleted!(network)
        result = Repo.query!(sql, params)
        leave!()
        result
      end)

    result.num_rows
  end

  defp run_as(sql, [network | _] = params, extract) when is_binary(network) do
    TenantGuard.check_sql!(sql)
    mode = if TenantGuard.adds_rows?(sql), do: :live, else: :any
    in_network(network, mode, fn -> extract.(Repo.query!(sql, params)) end)
  end

  # As the app role with `app.network_id` set, in a transaction of its own unless the unit of
  # work of that network is already running in this process (which looked at the status when it began).
  defp in_network(network, mode, fun) do
    case Process.get(@flag) do
      ^network ->
        fun.()

      nil ->
        transaction_of(network, mode, fun)

      other ->
        raise ArgumentError,
              "a statement for network #{inspect(network)} inside the unit of work of #{inspect(other)}"
    end
  end

  defp transaction_of(network, mode, fun) do
    {:ok, result} =
      Repo.transaction(fn ->
        enter!(network, mode)
        result = fun.()
        leave!()
        result
      end)

    result
  end

  @doc "Whether this process is inside the unit of work of `network`."
  @spec in_unit_of_work?(String.t()) :: boolean()
  def in_unit_of_work?(network), do: Process.get(@flag) == network

  @doc """
  Runs `fun` as the unit of work of `network`: its role and setting for the whole transaction. With `:live`
  it is refused with `:not_found` when the network is deleted (TN13); with `:locked` it takes the lock and
  `fun` looks at the status first; `:any` is for what removes the network.
  """
  @spec unit_of_work(String.t(), :live | :locked | :any, (-> result)) :: result
        when result: term()
  def unit_of_work(network, mode \\ :live, fun) do
    enter!(network, mode)
    Process.put(@flag, network)

    try do
      result = fun.()
      leave!()
      result
    after
      Process.delete(@flag)
    end
  end

  @enter "SELECT set_config('app.network_id', $1, true), set_config('role', 'tejente_app', true)"

  defp enter!(network, :any), do: Repo.query!(@enter, [network])

  # TN13. The lock comes before any other of the transaction, shared, so writers do not wait for each other;
  # whoever records that the network is deleted takes it exclusive. The status is read in a later statement:
  # one keeps the picture it started with, so the one that waited would not see the delete.
  defp enter!(network, :locked), do: Repo.query!("#{@enter}, #{@lock_shared}", [network])

  defp enter!(network, :live) do
    enter!(network, :locked)
    refuse_deleted!(network)
  end

  defp refuse_deleted!(network) do
    "SELECT 1 FROM knowledge.network_status WHERE network_id = $1 AND status = 'deleted'"
    |> Repo.query!([network])
    |> case do
      %{rows: []} -> :ok
      _ -> not_found!(network)
    end
  end

  @doc "What a write in a deleted network is answered."
  @spec not_found!(String.t()) :: no_return()
  def not_found!(network), do: raise(DomainError.new(:not_found, "Network #{network} not found"))

  @doc """
  Waits for every write under way in `network` and lets none begin until the transaction ends (TN13). Whoever
  takes it holds no other lock, so nobody can be waiting for them.
  """
  @spec wait_for_writers!(String.t(), timeout()) :: :ok
  def wait_for_writers!(network, timeout) do
    Repo.query!("SELECT #{@lock_exclusive}", [network], timeout: timeout)
    :ok
  end

  # Back to the login role and no network, so what runs next in the same connection (a sandboxed
  # test, a pooled connection) is not confined by this transaction's settings.
  defp leave! do
    Repo.query!(
      "SELECT set_config('role', 'none', true), set_config('app.network_id', '', true), set_config('app.instance', '', true)"
    )
  end

  @doc "Runs a query whose only column is `data` and decodes each row."
  @spec objects(String.t(), list()) :: [term()]
  def objects(sql, params),
    do: sql |> rows(params) |> Enum.map(fn [data] -> Codec.decode(data) end)

  @doc """
  `FOR UPDATE` inside a transaction: a concurrent writer of another area waits
  and then sees the committed row (ADR-017).
  """
  @spec for_update(Tx.reader()) :: String.t()
  def for_update(%Tx{}), do: " FOR UPDATE"
  def for_update(_scope), do: ""

  @spec network(Tx.reader()) :: String.t()
  def network(reader), do: Tx.network_id(reader)

  @doc """
  A vector as the text pgvector reads (`[1,2,3]`); queries cast it with
  `$n::text::vector` because the driver has no codec for the type.
  """
  @spec vector([number()]) :: String.t()
  def vector(values), do: "[" <> Enum.join(values, ",") <> "]"

  @doc """
  The time of the scope's clock. A world of tests (its `handle` is a process) uses
  `config :tejente_knowledge, :clock`, the clock of that world; everything else the system clock.
  """
  @spec now(Tx.reader()) :: DateTime.t()
  def now(reader) do
    scope = Tx.scope(reader)

    clock =
      if is_pid(scope.handle),
        do: Application.get_env(:tejente_knowledge, :clock, SystemClock),
        else: SystemClock

    clock.now(scope)
  end
end
