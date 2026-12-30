defmodule Tejente.Knowledge.Test.QueryCount do
  @moduledoc """
  Counts what a piece of code asks PostgreSQL, by the telemetry of the repos of the contexts (PF6).

  Two numbers matter (`docs/PERFORMANCE.md`): the **statements** sent (every one: `begin`, the settings of
  network and role, the query, the reset, `commit`) and the **reads** of tables among them (a `SELECT` or
  `WITH` that has a `FROM`).

  `count/2` keeps the queries of the calling process and of the tasks it starts, told apart by their
  `$callers`, so another test or a process of the application adds nothing. `of: pid` keeps those of that
  process instead (a LiveView), `of: :any` those of every process (a request served by another process: only
  in a test that runs alone). `repos:` limits the repos (default: all three). `annotate:` is a function of
  the telemetry metadata, run in the process that sent the query while its connection is still the same (in a
  transaction); the map it returns is merged into the statement.
  """

  @events %{
    knowledge: [:tejente, :knowledge, :shared, :infrastructure, :repo, :query],
    networks: [:tejente, :networks, :shared, :infrastructure, :repo, :query],
    accounts: [:tejente, :accounts, :shared, :infrastructure, :repo, :query]
  }

  @type statement :: %{
          required(:repo) => atom(),
          required(:sql) => String.t(),
          required(:params) => list(),
          optional(atom()) => term()
        }

  @doc "Runs `fun` and returns `{result, statements}`, in the order they were sent."
  @spec count((-> result), keyword()) :: {result, [statement()]} when result: term()
  def count(fun, opts \\ []) do
    ref = make_ref()
    repos = Keyword.get(opts, :repos, Map.keys(@events))
    events = Map.new(repos, &{Map.fetch!(@events, &1), &1})

    config = %{
      ref: ref,
      to: self(),
      of: Keyword.get(opts, :of, :caller),
      events: events,
      annotate: Keyword.get(opts, :annotate, fn _ -> %{} end)
    }

    :ok = :telemetry.attach_many(ref, Map.keys(events), &__MODULE__.handle/4, config)

    result =
      try do
        fun.()
      after
        :telemetry.detach(ref)
      end

    {result, drain(ref, [])}
  end

  @doc false
  def handle(event, _measurements, meta, config) do
    if counted?(config) do
      statement = %{repo: config.events[event], sql: meta.query, params: meta[:params] || []}
      send(config.to, {config.ref, Map.merge(statement, config.annotate.(meta))})
    end
  end

  defp counted?(%{of: :any}), do: true
  defp counted?(%{of: pid}) when is_pid(pid), do: self() == pid

  defp counted?(%{to: test}),
    do: self() == test or test in Process.get(:"$callers", [])

  defp drain(ref, acc) do
    receive do
      {^ref, statement} -> drain(ref, [statement | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  @doc "The statements that read a table."
  @spec reads([statement()]) :: [statement()]
  def reads(statements),
    do: Enum.filter(statements, &Regex.match?(~r/\A\s*(SELECT|WITH)\b.*\bFROM\b/is, &1.sql))

  @doc "`{reads, statements}` of a run."
  @spec numbers([statement()]) :: {non_neg_integer(), non_neg_integer()}
  def numbers(statements), do: {length(reads(statements)), length(statements)}

  @doc "`[{sql, times in small, times in large}]` of the queries sent more often in `large`, the telling ones first."
  @spec grown([statement()], [statement()]) :: [{String.t(), non_neg_integer(), pos_integer()}]
  def grown(small, large) do
    before = frequencies(small)

    for(
      {sql, n} <- frequencies(large),
      n > Map.get(before, sql, 0),
      do: {sql, before[sql] || 0, n}
    )
    |> Enum.sort_by(fn {sql, a, b} -> {around?(sql), a - b, sql} end)
  end

  # what every read of its own sends around its query: named last
  defp around?(sql), do: sql in ["begin", "commit"] or sql =~ "set_config"

  defp frequencies(statements),
    do: Enum.frequencies_by(statements, &(&1.sql |> String.split() |> Enum.join(" ")))

  @doc """
  Compares one operation run with little and with more data with what is written of it:
  `%{reads: {little, more}, statements: {little, more}, grows: nil | mark}`. The numbers are exact, so it
  fails when an operation grows more than written and also when it stops growing and keeps its mark. `mark`
  names the sprint that fixes it. The message of a failure names the queries that repeat.
  """
  @spec check(String.t(), [statement()], [statement()], map()) :: :ok | {:error, String.t()}
  def check(name, small, large, %{reads: {r1, r2}, statements: {s1, s2}, grows: mark}) do
    written = {{r1, r2}, {s1, s2}}
    {read1, sent1} = numbers(small)
    {read2, sent2} = numbers(large)
    measured = {{read1, read2}, {sent1, sent2}}

    cond do
      disagreement = disagreement(written, mark) ->
        {:error, "#{name}: #{disagreement}"}

      measured == written ->
        :ok

      true ->
        {:error,
         """
         #{name} #{headline(mark, read2 > read1 or sent2 > sent1)}.
           written:  #{shown(written)}
           measured: #{shown(measured)}
         #{repeated(small, large)}\
         """}
    end
  end

  # the mark and the written numbers have to say the same
  defp disagreement({{reads, more_reads}, {sent, more_sent}}, mark) do
    # fewer with more data is not growth: a page of many items may hold fewer kinds than one of few
    flat? = more_reads <= reads and more_sent <= sent

    cond do
      is_nil(mark) and not flat? ->
        "its written numbers grow, so it needs the mark of who fixes it"

      mark && flat? ->
        "its written numbers do not grow, so the mark #{mark} has to go"

      true ->
        nil
    end
  end

  defp headline(nil, true), do: "grows with the data"

  defp headline(mark, false) when mark != nil,
    do: "no longer grows: take off the mark #{mark} and write the new numbers"

  defp headline(_mark, _grows?), do: "changed its numbers"

  defp shown({{r1, r2}, {s1, s2}}), do: "reads #{r1} -> #{r2}, statements #{s1} -> #{s2}"

  defp repeated(small, large) do
    case grown(small, large) do
      [] -> "  no query is sent more often with more data"
      rows -> Enum.map_join(rows, "\n", fn {sql, a, b} -> "  repeated #{a}x -> #{b}x: #{sql}" end)
    end
  end
end
