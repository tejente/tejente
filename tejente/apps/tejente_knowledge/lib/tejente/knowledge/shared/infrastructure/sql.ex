defmodule Tejente.Knowledge.Shared.Infrastructure.Sql do
  @moduledoc """
  Small helpers of the Ecto adapters. The adapters write plain SQL: the objects live whole in `data` (see
  `Codec`) and the other columns only filter. Every query carries the network of its scope or transaction as
  `$1` (ADR-031).
  """
  alias Tejente.Knowledge.Shared.Domain.Tx
  alias Tejente.Knowledge.Shared.Infrastructure.{Codec, Repo, SystemClock, TenantGuard}

  @flag {__MODULE__, :network}

  @doc """
  Rows of a query (lists of columns). The network is the first parameter of
  every adapter query. It runs as the app role with `app.network_id` set, so
  Row Level Security holds even if the SQL forgot its filter (ADR-031).
  """
  @spec rows(String.t(), list()) :: [list()]
  def rows(sql, params), do: run_as(sql, params, & &1.rows)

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
  report. Runs as the app role with `app.instance = 'on'`, which the instance policies allow.
  """
  @spec instance_run(String.t(), list()) :: non_neg_integer()
  def instance_run(sql, params) do
    {:ok, result} =
      Repo.transaction(fn ->
        Repo.query!(
          "SELECT set_config('app.instance', 'on', true), set_config('role', 'tejente_app', true)"
        )

        result = Repo.query!(sql, params)
        leave!()
        result
      end)

    result.num_rows
  end

  defp run_as(sql, [network | _] = params, extract) when is_binary(network) do
    TenantGuard.check_sql!(sql)
    in_network(network, fn -> extract.(Repo.query!(sql, params)) end)
  end

  # As the app role with `app.network_id` set, in a transaction of its own unless the unit of
  # work of that network is already running in this process.
  defp in_network(network, fun) do
    case Process.get(@flag) do
      ^network ->
        fun.()

      nil ->
        transaction_of(network, fun)

      other ->
        raise ArgumentError,
              "a statement for network #{inspect(network)} inside the unit of work of #{inspect(other)}"
    end
  end

  defp transaction_of(network, fun) do
    {:ok, result} =
      Repo.transaction(fn ->
        enter!(network)
        result = fun.()
        leave!()
        result
      end)

    result
  end

  @doc "Whether this process is inside the unit of work of `network`."
  @spec in_unit_of_work?(String.t()) :: boolean()
  def in_unit_of_work?(network), do: Process.get(@flag) == network

  @doc "Runs `fun` as the unit of work of `network`: its role and setting for the whole transaction."
  @spec unit_of_work(String.t(), (-> result)) :: result when result: term()
  def unit_of_work(network, fun) do
    enter!(network)
    Process.put(@flag, network)

    try do
      result = fun.()
      leave!()
      result
    after
      Process.delete(@flag)
    end
  end

  defp enter!(network) do
    Repo.query!(
      "SELECT set_config('app.network_id', $1, true), set_config('role', 'tejente_app', true)",
      [network]
    )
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
