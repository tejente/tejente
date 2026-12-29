defmodule Tejente.Knowledge.Postgres.SystemPhaseTest do
  # XP15 (SPRINT-150, ADR-143): what a version and a work with a system look like to the release before.
  use ExUnit.Case, async: false

  import Tejente.Knowledge.Test.NoticesWorld, only: [start!: 1]
  import Tejente.Knowledge.Test.SystemPhaseWorld

  alias Tejente.Knowledge.ExternalSystems.Application.{Answer, Deliver, Disable, Resend}
  alias Tejente.Knowledge.Shared.Infrastructure.{Codec, Repo}
  alias Tejente.Knowledge.Test.InMemory.{Administrators, Clock, Sender}
  alias Tejente.Knowledge.Test.Postgres
  alias Tejente.Shared.Actor

  @moduletag :postgres

  setup_all do: Postgres.real_connections()

  setup do
    w = Postgres.world()
    Tejente.Knowledge.Test.NoticesWorld.system!(w, "extsys_a", areas: ["projects"])
    %{w: w}
  end

  defp stored(sql, id) do
    %{rows: [row]} = Repo.query!(sql, [id])
    row
  end

  test "XP15 the release before reads the version, the work and the case, and leaves the system",
       %{w: w} do
    created = delivery!(w)
    started = start!(w)
    id = to_system!(w, started)

    [data, systems] =
      stored(
        "SELECT data, systems FROM knowledge.workflow_versions WHERE id = $1",
        created.version_id
      )

    # what that release loads: a phase of a person who is not a member, never a key it does not know
    assert [_, %{responsible: %{person: "extsys_a"} = responsible}, _] =
             Codec.decode(data).phases

    assert Map.keys(responsible) == [:person]
    assert systems != nil

    [work, system] = stored("SELECT data, system FROM knowledge.work_items WHERE id = $1", id)
    assert system == "extsys_a"
    refute Map.has_key?(work["f"], "system")

    [kase] = stored("SELECT data FROM knowledge.cases WHERE id = $1", started.case_id)
    refute inspect(kase) =~ "system"
  end

  describe "answers at once, each on its own connection" do
    defp at_system(w) do
      if !Process.get(:workflow), do: Process.put(:workflow, delivery!(w))
      Sender.answer(w.env, {:ok, 204})
      started = start!(w)
      id = to_system!(w, started)
      %{started: started, id: id, code: code!(w)}
    end

    defp at_once(funs), do: funs |> Enum.map(&Task.async/1) |> Task.await_many(30_000)

    defp answer(w, action, code),
      do: fn -> Answer.run(w.d, action, code, %{reason: "Because."}) end

    # the works of the phase that follows the one of the system
    defp followers(w, case_id),
      do: Enum.filter(case!(w, case_id).steps, &(&1.phase == "review"))

    test "XP10 two closes open one next phase and answer the same", %{w: w} do
      for _ <- 1..5 do
        %{code: code, started: s} = at_system(w)

        assert [{:ok, first}, {:ok, second}] =
                 at_once([answer(w, :close, code), answer(w, :close, code)])

        assert first == second
        assert [_] = followers(w, s.case_id)
      end
    end

    test "XP10 a close and a block at once: one wins, the case moves once", %{w: w} do
      for _ <- 1..5 do
        %{code: code, id: id, started: s} = at_system(w)
        results = at_once([answer(w, :close, code), answer(w, :block, code)])
        assert Enum.any?(results, &match?({:ok, _}, &1))

        for {:error, error} <- results,
            do: assert(error.code in [:work_ended, :invalid_transition])

        assert work!(w, id).state in [:done, :blocked]
        assert length(followers(w, s.case_id)) <= 1
      end
    end

    test "XP10 a close against a person closing it: one of the two, never a deadlock", %{w: w} do
      for _ <- 1..5 do
        %{code: code, id: id, started: s} = at_system(w)
        results = at_once([answer(w, :close, code), fn -> close(w, "marta", id) end])

        assert [_] = Enum.filter(results, &match?({:ok, _}, &1))
        assert [_] = followers(w, s.case_id)
      end
    end

    test "XP10 a close against a disable or a resend: whole or refused", %{w: w} do
      Administrators.add(w.env, "user-1", "marta", "marta@acme.example")
      admin = %Actor{id: "user-1", kind: :user}

      for _ <- 1..3 do
        %{code: code, id: id} = at_system(w)
        [%{id: delivery} | _] = w.d.deliveries.recent(w.d.scope, "extsys_a", 1)
        resend = fn -> Resend.run(w.d, admin, %{id: "extsys_a", delivery: delivery}) end
        results = at_once([answer(w, :close, code), resend])

        case hd(results) do
          {:ok, _} -> assert work!(w, id).state == :done
          {:error, error} -> assert error.code == :invalid_code
        end
      end

      %{code: code, id: id} = at_system(w)

      [closed, {:ok, _}] =
        at_once([
          answer(w, :close, code),
          fn -> Disable.run(w.d, admin, %{id: "extsys_a"}) end
        ])

      state = work!(w, id).state
      assert match?({:ok, _}, closed) == (state == :done)
    end
  end

  describe "asked again late" do
    alias Tejente.Knowledge.ExternalSystems.Application.Reissue

    defp at(w, day),
      do: Clock.set(w.env, DateTime.add(~U[2026-12-10 10:00:00.000Z], day, :day))

    defp run!(w), do: {:ok, _} = Deliver.run(w.d)

    defp handoffs do
      [[n]] = Repo.query!("SELECT count(*) FROM knowledge.handoffs").rows
      n
    end

    defp late(w) do
      at(w, 0)
      delivery!(w)
      Sender.answer(w.env, {:ok, 204})
      started = start!(w)
      to_system!(w, started)
      run!(w)
      started.case_id
    end

    defp resend!(w, case_id) do
      {:ok, _} = Reissue.run(w.d, "marta", %{request_id: "again", id: case_id})
    end

    test "XP12 a code asked again on day 27 lasts its 7 days", %{w: w} do
      case_id = late(w)
      at(w, 27)
      run!(w)
      resend!(w, case_id)
      code = code!(w)

      at(w, 31)
      run!(w)
      assert {:ok, _} = Answer.run(w.d, :note, code, %{text: "a"})
      before = handoffs()

      at(w, 35)
      run!(w)
      assert handoffs() == before + 1
    end

    test "XP12 asked again on day 29 with the system down, the owner is told", %{w: w} do
      case_id = late(w)
      at(w, 29)
      run!(w)
      before = handoffs()
      Sender.answer(w.env, {:ok, 500})
      resend!(w, case_id)

      at(w, 32)
      run!(w)
      assert handoffs() == before + 1
    end
  end

  describe "locks" do
    # how many backends of this database wait for a lock
    defp waiting do
      [[n]] =
        Repo.query!(
          "SELECT count(*) FROM pg_stat_activity " <>
            "WHERE datname = current_database() AND wait_event_type = 'Lock'"
        ).rows

      n
    end

    defp until_one_waits(tries \\ 200)
    defp until_one_waits(0), do: flunk("nothing waited")

    defp until_one_waits(tries) do
      if waiting() == 0 do
        Process.sleep(10)
        until_one_waits(tries - 1)
      end
    end

    test "XP10 Send again takes its locks in the order of who holds the work", %{w: w} do
      Administrators.add(w.env, "user-1", "marta", "marta@acme.example")
      delivery!(w)
      Sender.answer(w.env, {:ok, 204})
      id = to_system!(w, start!(w))
      {:ok, _} = Deliver.run(w.d)
      [%{id: delivery} | _] = w.d.deliveries.recent(w.d.scope, "extsys_a", 1)
      test = self()

      # as case-resend and case-upgrade do: the area of the case, the work, then the delivery
      holder =
        Task.async(fn ->
          w.d.uow.in_area(w.d.scope, "projects", fn tx ->
            w.d.work.get(tx, id)
            send(test, :holds)
            receive do: (:go -> :ok)
            w.d.deliveries.get(tx, delivery)
          end)
        end)

      assert_receive :holds, 5_000

      resend =
        Task.async(fn ->
          Resend.run(w.d, %Actor{id: "user-1", kind: :user}, %{
            id: "extsys_a",
            delivery: delivery
          })
        end)

      until_one_waits()
      send(holder.pid, :go)

      assert %{id: ^delivery} = Task.await(holder, 15_000)
      assert {:ok, _} = Task.await(resend, 15_000)
    end
  end

  describe "two servers" do
    test "XP11 tell the owner once", %{w: w} do
      Clock.set(w.env, ~U[2026-12-10 10:00:00.000Z])
      delivery!(w)
      Sender.answer(w.env, {:ok, 204})
      id = to_system!(w, start!(w))
      {:ok, _} = Deliver.run(w.d)
      Clock.set(w.env, ~U[2026-12-18 10:00:00.000Z])

      count = fn ->
        [[n]] = Repo.query!("SELECT count(*) FROM knowledge.handoffs").rows
        n
      end

      before = count.()

      1..4
      |> Enum.map(fn _ -> Task.async(fn -> Deliver.run(w.d) end) end)
      |> Task.await_many(30_000)

      assert count.() == before + 1
      assert %{id: "extsys_a"} = work!(w, id).system
    end
  end
end
