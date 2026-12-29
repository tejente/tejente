defmodule Tejente.Knowledge.NoticeDeliveryTest do
  # XN9-XN13 (SPRINT-149, ADR-142): how the notices are sent, tried again, stopped, shown and forgotten.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.NoticesWorld

  alias Tejente.Knowledge.ExternalSystems.Application.{
    Change,
    Deliver,
    Deliveries,
    Disable,
    Enable,
    Failing,
    Resend,
    SendTest
  }

  alias Tejente.Knowledge.ExternalSystems.Domain.{ExternalSystem, Signature}
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory.{Administrators, Clock, Sender}
  alias Tejente.Shared.Actor

  @at ~U[2026-12-10 10:00:00.000Z]
  @admin %Actor{id: "user-1", kind: :user}

  setup do
    w = Fixture.setup()
    system!(w, "extsys_a")
    Clock.set(w.env, @at)
    Administrators.add(w.env, "user-1", "marta", "marta@acme.example")
    Sender.answer(w.env, {:ok, 204})
    w
  end

  defp run(w) do
    {:ok, result} = Deliver.run(w.d)
    result
  end

  defp sent(w), do: Sender.sent(w.env)
  # without the tests that confirming an address sends
  defp notices(w), do: Enum.filter(sent(w), &(JSON.decode!(&1.body)["type"] == "notice"))

  defp later(w, seconds),
    do: Clock.set(w.env, DateTime.add(w.d.clock.now(w.d.scope), seconds, :second))

  defp rows(w, system \\ "extsys_a"),
    do: w.d.deliveries.recent(w.d.scope, system, 100) |> Enum.reverse()

  defp names(messages), do: Enum.map(messages, &JSON.decode!(&1.body)["event"]["name"])

  defp started(w, events \\ ["case.started", "case.advanced"]) do
    workflow!(w, %{notifies: [asks("extsys_a", events)]})
    start!(w)
  end

  test "XN9 sends each notice once, signed, under its id, with the case as it is when sent", w do
    %{work_id: analyse} = started(w)
    plan = close!(w, analyse)
    assert is_binary(plan)

    assert %{sent: 2, failed: 0} = run(w)
    assert names(sent(w)) == ["case.started", "case.advanced"]
    [first, second] = sent(w)
    assert [first.id, second.id] == Enum.map(rows(w), & &1.id)
    assert first.url == "https://extsys_a.example.com/hook"
    assert Signature.sign(first.secret, first.id, first.at, first.body) =~ "v1,"
    assert first.secret == secret()
    # composed when sent: both tell the phase of now
    assert Enum.map([first, second], &JSON.decode!(&1.body)["case"]["phase"]) ==
             ["planificacion", "planificacion"]

    assert [%{state: :delivered, result: :delivered, status: 204, attempts: 1} | _] = rows(w)
    assert %{sent: 0} = run(w)
    assert length(sent(w)) == 2
  end

  test "XN9 a system that is down gets each notice when it is back, with the same id", w do
    %{work_id: analyse} = started(w)
    close!(w, analyse)
    Sender.answer(w.env, {:error, :unreachable})

    assert %{sent: 0, failed: 1} = run(w)
    assert [%{state: :waiting, result: :unreachable, attempts: 1} = first, _] = rows(w)
    assert DateTime.compare(first.next_attempt_at, @at) == :gt

    # nothing before its time
    before = length(sent(w))
    later(w, 30)
    run(w)
    assert Enum.count(sent(w), &(&1.id == first.id)) == 1
    assert length(sent(w)) >= before

    Sender.answer(w.env, {:ok, 200})

    for _ <- 1..3 do
      later(w, 3600)
      run(w)
    end

    ids = Enum.map(rows(w), & &1.id)
    assert Enum.all?(rows(w), &(&1.state == :delivered))
    assert MapSet.new(sent(w), & &1.id) == MapSet.new(ids)
  end

  test "XN9 waits longer each time and drops after 48 hours, and the log says so", w do
    started(w, ["case.started"])
    Sender.answer(w.env, {:ok, 500})

    waits =
      Stream.repeatedly(fn ->
        run(w)
        [row] = rows(w)
        now = w.d.clock.now(w.d.scope)

        if row.state == :waiting do
          wait = DateTime.diff(row.next_attempt_at, now)
          later(w, wait)
          wait
        end
      end)
      |> Enum.take_while(& &1)

    assert Enum.take(waits, 7) == [60, 120, 300, 900, 1800, 3600, 7200]
    assert [%{state: :dropped, result: :expired, status: 500} = row] = rows(w)
    assert row.attempts == length(sent(w))
    assert Enum.all?(sent(w), &(&1.id == row.id))
    assert DateTime.diff(row.finished_at, @at, :hour) == 48
    # the last one was tried just before the end
    assert DateTime.diff(List.last(sent(w)).at, @at) >= 48 * 3600 - 3600
  end

  test "XN10 disabling stops what waited, also when it is enabled again before the sender runs",
       w do
    started(w)
    {:ok, _} = Disable.run(w.d, @admin, %{id: "extsys_a"})
    assert [%{state: :dropped, result: :disabled}] = rows(w)
    {:ok, _} = Enable.run(w.d, @admin, %{id: "extsys_a", ip: nil, mail?: true})
    assert %{sent: 0, failed: 0} = run(w)
    assert notices(w) == []
  end

  test "XN10 an area taken away stops what waited for it", w do
    system!(w, "extsys_b", areas: ["projects", "regulations"])
    workflow!(w, %{notifies: [asks("extsys_b", ["case.started"])]})
    start!(w)

    {:ok, _} =
      Change.run(w.d, @admin, %{id: "extsys_b", areas: ["regulations"], ip: nil, mail?: true})

    assert [%{state: :dropped, result: :area}] = rows(w, "extsys_b")
    run(w)
    assert sent(w) == []
  end

  test "XN10 the system is read again before each one: disabled or narrowed gets nothing", w do
    started(w)

    write(w.d, fn tx ->
      system = w.d.external_systems.get(tx, "extsys_a")
      w.d.external_systems.update(tx, ExternalSystem.disable(system))
    end)

    run(w)
    assert sent(w) == []
    assert [%{state: :dropped, result: :disabled}] = rows(w)
  end

  test "XN10 a system with a change waiting is sent to with what is confirmed", w do
    started(w)

    {:ok, _} =
      Change.run(w.d, @admin, %{
        id: "extsys_a",
        url: "https://other.example.com/in",
        ip: nil,
        mail?: true
      })

    run(w)
    assert [%{url: "https://extsys_a.example.com/hook"}] = sent(w)
  end

  test "XN9 values that cannot be read are tried again like a failure", w do
    started(w)

    write(w.d, fn tx ->
      system = w.d.external_systems.get(tx, "extsys_a")
      confirmed = %{system.confirmed | url: nil, secret: nil}
      w.d.external_systems.update(tx, %{system | confirmed: confirmed})
    end)

    assert %{failed: 1} = run(w)
    assert sent(w) == []
    assert [%{state: :waiting, result: :unreadable, attempts: 1}] = rows(w)
  end

  test "XN11 one that fails delays no other", w do
    system!(w, "extsys_b", url: "https://b.example.com/in")

    workflow!(w, %{
      notifies: [
        asks("extsys_a", ["case.started", "case.advanced"]),
        asks("extsys_b", ["case.started", "case.advanced"])
      ]
    })

    %{work_id: analyse} = start!(w)
    close!(w, analyse)
    test = self()

    # the first call of extsys_a is held until extsys_b had both of its notices
    w =
      put_in(w.d.webhooks, __MODULE__.Holding)

    Process.register(test, :xn11)

    assert {:ok, %{sent: 2, failed: 1}} = Deliver.run(w.d)
    assert_received {:called, "https://b.example.com/in"}
    assert Enum.all?(rows(w, "extsys_b"), &(&1.state == :delivered))
    # after the first failure the rest of a system waits for the next run
    assert [%{attempts: 1}, %{attempts: 0}] = rows(w)
  end

  defmodule Holding do
    @moduledoc false
    def deliver(_scope, %{url: "https://b.example.com/in" = url}) do
      send(:xn11, {:called, url})
      {:ok, 200}
    end

    def deliver(_scope, _message), do: {:error, :unreachable}
  end

  test "XN11 a system that hangs holds back no other", w do
    system!(w, "extsys_b", url: "https://b.example.com/in")

    workflow!(w, %{
      notifies: [
        asks("extsys_a", ["case.started"]),
        asks("extsys_b", ["case.started"])
      ]
    })

    start!(w)
    Process.register(self(), :xn11_hanging)
    w = put_in(w.d.webhooks, __MODULE__.Hanging)
    run = Task.async(fn -> Deliver.run(w.d) end)

    assert_receive {:hanging, held}, 1000
    # the other one is called while the first has not answered
    assert_receive {:called, "https://b.example.com/in"}, 1000
    send(held, :answer)
    assert {:ok, %{sent: 2, failed: 0}} = Task.await(run)
  end

  defmodule Hanging do
    @moduledoc false
    def deliver(_scope, %{url: "https://b.example.com/in" = url}) do
      send(:xn11_hanging, {:called, url})
      {:ok, 200}
    end

    def deliver(_scope, _message) do
      send(:xn11_hanging, {:hanging, self()})

      receive do
        :answer -> {:ok, 200}
      after
        5000 -> {:error, :unreachable}
      end
    end
  end

  test "XN9 any notice a system takes brings forward those that wait for it", w do
    %{work_id: analyse} = started(w)
    Sender.answer(w.env, {:ok, 500})
    run(w)
    close!(w, analyse)
    Sender.answer(w.env, {:ok, 204})
    later(w, 1)

    # only the new one is due, and it had never failed: the older one goes right after it
    assert %{sent: 2, failed: 0} = run(w)
    assert names(notices(w)) == ["case.started", "case.advanced", "case.started"]
    assert Enum.all?(rows(w), &(&1.state == :delivered))
  end

  defmodule Picky do
    @moduledoc false
    # 400 for the cases named "Rejected…", 200 for the rest
    def deliver(_scope, message) do
      name = JSON.decode!(message.body)["case"]["name"]
      {:ok, if(String.starts_with?(name, "Rejected"), do: 400, else: 200)}
    end
  end

  defp subscribed(w), do: workflow!(w, %{notifies: [asks("extsys_a", ["case.started"])]})

  test "XN11 what is rejected holds back nothing new and keeps its own waits", w do
    subscribed(w)
    w = put_in(w.d.webhooks, Picky)
    rejected = for n <- 1..5, do: start!(w, "Rejected #{n}").case_id
    assert %{sent: 0, failed: 5} = run(w)

    for minute <- 1..60 do
      later(w, 60)
      %{case_id: case_id} = start!(w, "New #{minute}")
      assert %{sent: 1} = run(w)
      assert [%{state: :delivered, attempts: 1}] = Enum.filter(rows(w), &(&1.case_id == case_id))
    end

    # XN9: tried at minutes 0, 1, 3, 8, 23 and 53, the next one an hour later
    for row <- rows(w), row.case_id in rejected do
      assert %{state: :waiting, attempts: 6, status: 400} = row
      assert DateTime.diff(row.next_attempt_at, row.tried_at) == 3600
    end
  end

  test "XN9 after hours down, everything that waits goes in the run after it is back", w do
    subscribed(w)
    Sender.answer(w.env, {:error, :unreachable})

    for minute <- 0..180 do
      if rem(minute, 30) == 0, do: start!(w, "Case #{minute}")
      run(w)
      later(w, 60)
    end

    assert Enum.all?(rows(w), &(&1.state == :waiting and &1.attempts > 0))

    Sender.answer(w.env, {:ok, 200})
    start!(w, "After")
    assert %{sent: 8, failed: 0} = run(w)
    assert Enum.all?(rows(w), &(&1.state == :delivered))
  end

  test "XN12 one that is being sent cannot be sent again until its lease ends", w do
    started(w, ["case.started"])
    now = w.d.clock.now(w.d.scope)

    claimed =
      write(w.d, fn tx ->
        w.d.deliveries.claim(tx, "extsys_a", now, DateTime.add(now, 60, :second))
      end)

    cmd = %{id: "extsys_a", delivery: claimed.id}

    assert {:error, %{code: :invalid_transition, message: "That notice is being sent" <> _}} =
             Resend.run(w.d, @admin, cmd)

    # the lease is kept: no other server takes it meanwhile
    assert %{sent: 0} = run(w)
    later(w, 61)
    assert {:ok, _} = Resend.run(w.d, @admin, cmd)
    assert %{sent: 1} = run(w)
  end

  test "XN11 a notice claimed by another server is not sent until its lease ends", w do
    started(w, ["case.started"])
    now = w.d.clock.now(w.d.scope)

    claimed =
      write(w.d, fn tx ->
        w.d.deliveries.claim(tx, "extsys_a", now, DateTime.add(now, 60, :second))
      end)

    assert claimed.attempts == 1
    assert %{sent: 0} = run(w)
    later(w, 61)
    assert %{sent: 1} = run(w)
    assert [%{id: id}] = sent(w)
    assert id == claimed.id
  end

  test "XN12 the last deliveries, send again with the same id and the warning", w do
    started(w, ["case.started"])
    Sender.answer(w.env, {:ok, 500})
    run(w)

    assert {:ok, %{deliveries: [row]}} = Deliveries.run(w.d, @admin, %{id: "extsys_a"})

    assert %{event: "case.started", result: :http, status: 500, attempts: 1, state: :waiting} =
             row

    assert {:ok, %{failing: failing}} = Failing.run(w.d, @admin, %{})
    assert MapSet.to_list(failing) == ["extsys_a"]

    Sender.answer(w.env, {:ok, 200})
    assert {:ok, _} = Resend.run(w.d, @admin, %{id: "extsys_a", delivery: row.id})
    run(w)
    assert [_, %{id: again}] = sent(w)
    assert again == row.id
    assert {:ok, %{failing: none}} = Failing.run(w.d, @admin, %{})
    assert MapSet.size(none) == 0
  end

  test "XN12 sending again is refused for who is not allowed, disabled or not an administrator",
       w do
    started(w, ["case.started"])
    run(w)
    [row] = rows(w)
    agent = %Actor{id: "agent-1", kind: :api_key}

    for actor <- [%Actor{id: "user-9", kind: :user}, agent] do
      assert {:error, %{code: :forbidden}} = Deliveries.run(w.d, actor, %{id: "extsys_a"})
      assert {:error, %{code: :forbidden}} = Failing.run(w.d, actor, %{})
      assert {:error, %{code: :forbidden}} = SendTest.run(w.d, actor, %{id: "extsys_a"})

      assert {:error, %{code: :forbidden}} =
               Resend.run(w.d, actor, %{id: "extsys_a", delivery: row.id})
    end

    system!(w, "extsys_b")

    assert {:error, %{code: :not_found}} =
             Resend.run(w.d, @admin, %{id: "extsys_b", delivery: row.id})

    {:ok, _} = Disable.run(w.d, @admin, %{id: "extsys_a"})

    assert {:error, %{code: :invalid_transition}} =
             Resend.run(w.d, @admin, %{id: "extsys_a", delivery: row.id})
  end

  test "XN12 send a test reaches an active system, changes nothing of it and counts to the 10",
       w do
    before = w.d.external_systems.get(w.d.scope, "extsys_a")
    Sender.answer(w.env, {:ok, 500})

    assert {:ok, %{outcome: %{result: :status, status: 500}}} =
             SendTest.run(w.d, @admin, %{id: "extsys_a"})

    assert [message] = sent(w)
    assert %{"type" => "test"} = JSON.decode!(message.body)
    system = w.d.external_systems.get(w.d.scope, "extsys_a")
    assert ExternalSystem.state(system) == :active
    assert %{system | tests: []} == %{before | tests: []}

    for _ <- 1..9, do: {:ok, _} = SendTest.run(w.d, @admin, %{id: "extsys_a"})

    assert {:error, %{code: :rate_limited}} = SendTest.run(w.d, @admin, %{id: "extsys_a"})

    system!(w, "extsys_c", pending: true)

    assert {:error, %{code: :invalid_transition}} =
             SendTest.run(w.d, @admin, %{id: "extsys_c"})
  end

  test "XN13 the log is purged after 30 days and no line of it or of the logger holds a case",
       w do
    %{work_id: analyse} = started(w)
    close!(w, analyse, "Secret reason")

    Sender.answer(w.env, {:ok, 500})

    log = ExUnit.CaptureLog.capture_log(fn -> run(w) end)
    refute log =~ "Secret"
    refute inspect(rows(w), limit: :infinity) =~ "Secret"

    Sender.answer(w.env, {:ok, 200})
    later(w, 3600)
    run(w)
    later(w, 29 * 86_400)
    run(w)
    assert length(rows(w)) == 2
    later(w, 2 * 86_400)
    run(w)
    assert rows(w) == []
  end
end
