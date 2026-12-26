defmodule Tejente.Shared.PoolBudget do
  @moduledoc """
  The connection budget of a process: how many Postgres connections it may open, all repos together,
  and the share of each context (ADR-075). Pure: `config/runtime.exs` passes the environment in.

    * `TEJENTE_POOL_BUDGET` — total of the process (default 30).
    * `TEJENTE_POOL_KNOWLEDGE`, `TEJENTE_POOL_ACCOUNTS`, `TEJENTE_POOL_NETWORKS` — share of each context; the ones not
      set split what is left of the budget by weight. The shares of knowledge and networks are at least 2:
      their periodic processes hold one connection for a lock and work on another (SPRINT-051, ADR-127).
    * `TEJENTE_DB_MAX_CONNECTIONS` — `max_connections` of the server; when set,
      `budget * (1 + TEJENTE_DEPLOY_OVERLAP)` must fit in it.
    * `TEJENTE_DEPLOY_OVERLAP` — old processes still connected while a new one starts (default 1).

  The budget counts pool connections only: the `LISTEN` connections of the notifiers are apart.
  """

  @default_budget 30
  # the one place that says how much each context needs, for production and for the tests
  @weights [knowledge: 4, accounts: 2, networks: 2]
  # the test repo of the event bus only exists in the test environment
  @test_weights @weights ++ [event_bus: 1]
  @test_budget 45
  # a context not listed needs 1: the periodic processes of these hold two at once (SPRINT-051, ADR-127)
  @minimums [knowledge: 2, networks: 2]
  @default_overlap 1

  @type pools :: [{atom, pos_integer}]
  @type t :: %{budget: pos_integer, pools: pools, warning: String.t() | nil}

  @doc "Reads and validates the budget from the environment (a map, as `System.get_env/0` gives it)."
  @spec read(%{optional(String.t()) => String.t()}) :: {:ok, t} | {:error, String.t()}
  def read(env) do
    with {:ok, budget} <- integer(env, "TEJENTE_POOL_BUDGET", 1, @default_budget),
         {:ok, explicit} <- explicit_shares(env),
         {:ok, pools} <- shares(budget, explicit),
         {:ok, overlap} <- integer(env, "TEJENTE_DEPLOY_OVERLAP", 0, @default_overlap),
         {:ok, max} <- integer(env, "TEJENTE_DB_MAX_CONNECTIONS", 1, nil),
         {:ok, warning} <- fit(budget, overlap, max) do
      {:ok, %{budget: budget, pools: pools, warning: warning}}
    end
  end

  @doc """
  Pools of the test environment for a server with `max_connections`: two test processes at once
  (`scripts/verify.sh`) must fit, the same rule as a deploy with an overlap of 1.
  """
  @spec test_pools(pos_integer) :: pools
  def test_pools(max_connections) do
    pools = split(min(@test_budget, div(max_connections, 1 + @default_overlap)), @test_weights)

    case short(pools) do
      [] ->
        pools

      short ->
        raise ArgumentError,
              "max_connections=#{max_connections} is too small for the tests: " <> needs(short)
    end
  end

  @doc """
  How many test processes fit at once in a server with `max_connections`, each with `test_pools/1`:
  the number of partitions of the web suite, in `scripts/verify.sh` and in CI.
  """
  @spec test_partitions(pos_integer) :: pos_integer
  def test_partitions(max_connections) do
    per_process = max_connections |> test_pools() |> Keyword.values() |> Enum.sum()
    div(max_connections, per_process)
  end

  defp explicit_shares(env) do
    Enum.reduce_while(@weights, {:ok, []}, fn {app, _weight}, {:ok, acc} ->
      case integer(env, variable(app), 1, nil) do
        {:ok, nil} -> {:cont, {:ok, acc}}
        {:ok, size} -> {:cont, {:ok, acc ++ [{app, size}]}}
        error -> {:halt, error}
      end
    end)
  end

  defp shares(budget, explicit) do
    rest = Enum.reject(@weights, fn {app, _} -> Keyword.has_key?(explicit, app) end)
    left = budget - Enum.sum(Keyword.values(explicit))
    derived = if rest == [] or left < 0, do: [], else: split(left, rest)

    cond do
      left < 0 ->
        {:error,
         "the pools asked for (#{describe(explicit)}) do not fit in TEJENTE_POOL_BUDGET=#{budget}: " <>
           "raise TEJENTE_POOL_BUDGET or lower them"}

      Enum.any?(derived, fn {_app, size} -> size < 1 end) ->
        {:error,
         "TEJENTE_POOL_BUDGET=#{budget} leaves no connection for " <>
           Enum.map_join(rest, ", ", fn {app, _} -> variable(app) end) <>
           if(explicit == [], do: "", else: " after #{describe(explicit)}") <>
           ": raise TEJENTE_POOL_BUDGET"}

      true ->
        @weights
        |> Enum.map(fn {app, _} -> {app, Keyword.get(explicit, app, derived[app])} end)
        |> enough(budget)
    end
  end

  defp enough(pools, budget) do
    case short(pools) do
      [] -> {:ok, pools}
      short -> {:error, "TEJENTE_POOL_BUDGET=#{budget}: " <> needs(short)}
    end
  end

  # the contexts below their minimum, as `{app, size, minimum}`
  defp short(pools) do
    for {app, minimum} <- @minimums, pools[app] < minimum, do: {app, pools[app], minimum}
  end

  defp needs(short) do
    Enum.map_join(short, ", ", fn {app, size, minimum} ->
      "#{variable(app)} needs at least #{minimum} connections, got #{size}"
    end)
  end

  # largest remainder, so the parts always add up to `total`; a tie goes to the first listed
  defp split(total, weights) do
    sum = weights |> Keyword.values() |> Enum.sum()
    floors = Enum.map(weights, fn {app, w} -> {app, div(total * w, sum), rem(total * w, sum)} end)
    spare = total - Enum.sum(Enum.map(floors, &elem(&1, 1)))

    extra =
      floors
      |> Enum.sort_by(&elem(&1, 2), :desc)
      |> Enum.take(spare)
      |> Enum.map(&elem(&1, 0))

    Enum.map(floors, fn {app, n, _} -> {app, if(app in extra, do: n + 1, else: n)} end)
  end

  defp fit(budget, overlap, nil) do
    {:ok,
     "TEJENTE_DB_MAX_CONNECTIONS is not set: cannot check that TEJENTE_POOL_BUDGET=#{budget} times " <>
       "(1 + TEJENTE_DEPLOY_OVERLAP=#{overlap}) fits in the database server"}
  end

  defp fit(budget, overlap, max) do
    peak = budget * (1 + overlap)

    if peak <= max,
      do: {:ok, nil},
      else:
        {:error,
         "TEJENTE_POOL_BUDGET=#{budget} times (1 + TEJENTE_DEPLOY_OVERLAP=#{overlap}) is #{peak}, " <>
           "more than TEJENTE_DB_MAX_CONNECTIONS=#{max}"}
  end

  defp integer(env, name, minimum, default) do
    case String.trim(Map.get(env, name) || "") do
      "" ->
        {:ok, default}

      value ->
        case Integer.parse(value) do
          {n, ""} when n >= minimum -> {:ok, n}
          _ -> {:error, "#{name} must be a whole number of #{minimum} or more, got #{value}"}
        end
    end
  end

  defp variable(app), do: "TEJENTE_POOL_" <> String.upcase(Atom.to_string(app))

  defp describe(shares),
    do: Enum.map_join(shares, ", ", fn {app, size} -> "#{variable(app)}=#{size}" end)
end
