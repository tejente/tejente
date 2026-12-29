defmodule TejenteWeb.QueryCountsTest do
  @moduledoc """
  SPRINT-155 (PF7, PF8): the queries of each operation of `TejenteWeb.Test.Operations`, in a network with 2
  and in one with 12 of what it lists, made by this test. Exact numbers, in the order of the operations;
  `docs/PERFORMANCE.md` says how to read them.

  A row is `{operation, reads, statements, listed, mark}`, each pair `{with 2, with 12}`. `mark` is `nil` for
  an operation whose numbers do not grow, and else names the sprint that fixes it: whoever fixes it writes
  the new numbers and takes the mark off.
  """
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Test.QueryCount
  alias TejenteWeb.Test.{McpHelpers, Operations, OperationsWorld}

  # grows with the data and no sprint of the queue fixes it
  @no_sprint "no sprint yet"

  @table [
    {"search", {28, 110}, {142, 552}, {6, 36}, "SPRINT-160"},
    {"search answered by documents only", {39, 134}, {198, 673}, {2, 5}, "SPRINT-160"},
    {"explore answerable", {16, 74}, {82, 382}, {2, 12}, "SPRINT-161"},
    {"explore popular", {4, 14}, {20, 70}, {6, 20}, "SPRINT-161"},
    {"explore likely_gaps", {20, 85}, {106, 451}, {3, 13}, "SPRINT-161"},
    {"explore for_me", {26, 114}, {133, 583}, {10, 20}, "SPRINT-161"},
    {"review_queue", {28, 118}, {141, 591}, {2, 12}, "SPRINT-161"},
    {"get_claim", {20, 52}, {100, 260}, {2, 12}, "SPRINT-160"},
    {"list_claims", {2, 2}, {10, 10}, {2, 12}, nil},
    {"list_pending", {30, 90}, {155, 454}, {9, 20}, "SPRINT-161"},
    {"list_pending count_only", {12, 52}, {60, 260}, {9, 49}, "SPRINT-161"},
    {"skill list", {9, 39}, {45, 195}, {2, 12}, "SPRINT-161"},
    {"custody list", {2, 2}, {10, 10}, {8, 48}, nil},
    {"work search", {6, 16}, {26, 76}, {4, 24}, "SPRINT-163"},
    {"workflow case-search", {5, 15}, {25, 75}, {2, 12}, "SPRINT-163"},
    {"pointer search", {4, 14}, {20, 70}, {2, 12}, "SPRINT-163"},
    {"entity search", {2, 2}, {10, 10}, {3, 13}, nil},
    {"whoami", {23, 33}, {103, 153}, {17, 97}, @no_sprint},
    {"configuration of one request", {7, 7}, {11, 11}, nil, nil},
    {"pending without a tray", {35, 105}, {173, 523}, {17, 97}, "SPRINT-161"},
    {"pending from its tray", {36, 156}, {176, 776}, {17, 97}, "SPRINT-161"},
    {"tray round after a change", {19, 29}, {48, 58}, nil, "SPRINT-159"},
    {"idle poll of the listener", {1, 1}, {5, 5}, nil, nil},
    {"idle poll of the trays", {1, 1}, {5, 5}, nil, nil},
    {"idle configuration of the ticks", {7, 7}, {11, 11}, nil, nil},
    {"idle tick access_expiry", {2, 2}, {12, 12}, nil, nil},
    {"idle tick case_overdue", {2, 2}, {12, 12}, nil, nil},
    {"idle tick deliver_notices", {2, 2}, {12, 12}, nil, nil},
    {"idle tick escalate_disputes", {2, 2}, {12, 12}, nil, nil},
    {"idle tick expire_claims", {2, 2}, {12, 12}, nil, nil},
    {"idle tick expire_documents", {2, 2}, {12, 12}, nil, nil},
    {"idle tick expire_handoffs", {2, 2}, {12, 12}, nil, nil},
    {"idle tick expire_secrets", {4, 4}, {16, 16}, nil, nil},
    {"idle tick external_notices", {4, 4}, {25, 25}, nil, nil},
    {"idle tick index_claim_aliases", {6, 26}, {32, 132}, nil, @no_sprint},
    {"idle tick pending_verify", {2, 2}, {12, 12}, nil, nil},
    {"idle tick pointer_health", {13, 63}, {61, 281}, nil, @no_sprint},
    {"idle tick purge_subscriptions", {2, 2}, {13, 13}, nil, nil},
    {"idle tick run_imports", {2, 2}, {12, 12}, nil, nil},
    {"idle tick skill_follow", {2, 2}, {12, 12}, nil, nil},
    {"idle tick work_dependencies", {2, 2}, {12, 12}, nil, nil},
    {"idle tick work_overdue", {2, 2}, {12, 12}, nil, nil},
    {"idle tick workflow_mails", {5, 5}, {29, 29}, nil, nil}
  ]

  # What one network where nothing happens costs a node in a minute: 12 polls of its trays (one every 5 s)
  # and one round of the processes (a tick of each every 60 s, with one configuration for all). The poll of
  # the listener is one for all the networks.
  @idle_minute %{reads: {77, 147}, statements: {391, 711}}

  @moduletag capture_log: true

  setup_all do
    McpHelpers.real_connections()
    McpHelpers.use_disk_vault()
    :ok
  end

  @tag timeout: 300_000
  test "PF7 each operation sends the queries written, with 2 and with 12 of what it lists" do
    worlds = for n <- [2, 12], do: OperationsWorld.build(n)
    Enum.each(worlds, &Operations.warm_up/1)

    operations = Operations.all()
    assert Enum.map(operations, & &1.name) == Enum.map(@table, &elem(&1, 0))

    failures =
      for {operation, {name, {r1, r2}, {s1, s2}, listed, mark}} <- Enum.zip(operations, @table) do
        [{small, l1}, {large, l2}] = Enum.map(worlds, &measure(operation, &1))
        written = %{reads: {r1, r2}, statements: {s1, s2}, grows: mark}

        [
          QueryCount.check(name, small, large, written),
          (listed || {nil, nil}) == {l1, l2} ||
            {:error, "#{name} listed #{inspect({l1, l2})}, written #{inspect(listed)}"}
        ]
      end

    case for {:error, message} <- List.flatten(failures), do: message do
      [] -> :ok
      messages -> flunk(Enum.join(messages, "\n"))
    end
  end

  test "PF8 a minute of an idle network is what its rounds add up to" do
    rounds =
      for {"idle " <> what, reads, statements, _, _} <- @table, what != "poll of the listener" do
        {if(what == "poll of the trays", do: 12, else: 1), reads, statements}
      end

    assert length(rounds) == 2 + length(Operations.processes())

    assert %{reads: minute(rounds, 1), statements: minute(rounds, 2)} == @idle_minute
  end

  # `{with 2, with 12}` of the column `at` of `rounds`, each as often as it runs in a minute
  defp minute(rounds, at) do
    sum = fn side ->
      Enum.sum(for round <- rounds, do: elem(round, 0) * elem(elem(round, at), side))
    end

    {sum.(0), sum.(1)}
  end

  defp measure(operation, context) do
    if operation.before, do: operation.before.(context)
    {answer, statements} = QueryCount.count(fn -> operation.run.(context) end)
    {statements, operation.listed && operation.listed.(answer)}
  end
end
