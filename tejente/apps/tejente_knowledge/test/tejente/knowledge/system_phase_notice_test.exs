defmodule Tejente.Knowledge.SystemPhaseNoticeTest do
  # XP3, XP4, XP9 (SPRINT-150, ADR-143): the notice of the phase, its links and its code.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.NoticesWorld,
    only: [asks: 2, key: 1, start!: 1, system!: 3, write: 2]

  import Tejente.Knowledge.Test.SystemPhaseWorld

  alias Tejente.Knowledge.ExternalSystems.Application.{Deliver, Disable, Resend}
  alias Tejente.Knowledge.ExternalSystems.Domain.PhaseCode
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory.{Administrators, Clock, Env, Sender}
  alias Tejente.Knowledge.Work.Application, as: Works
  alias Tejente.Shared.Actor

  @at ~U[2026-12-10 10:00:00.000Z]
  @admin %Actor{id: "user-1", kind: :user}

  setup do
    w = world()
    Clock.set(w.env, @at)
    Administrators.add(w.env, "user-1", "marta", "marta@acme.example")
    Sender.answer(w.env, {:ok, 204})
    %{w: w}
  end

  defp run(w) do
    {:ok, result} = Deliver.run(w.d)
    result
  end

  defp later(w, seconds),
    do: Clock.set(w.env, DateTime.add(w.d.clock.now(w.d.scope), seconds, :second))

  defp notices(w) do
    for %{body: body} = sent <- Sender.sent(w.env),
        decoded = JSON.decode!(body),
        decoded["type"] == "notice",
        do: Map.put(decoded, "url", sent.url)
  end

  defp with_actions(w), do: Enum.filter(notices(w), & &1["actions"])

  defp rows(w, system \\ "extsys_a"),
    do: w.d.deliveries.recent(w.d.scope, system, 100) |> Enum.reverse()

  defp at_system(w, extra \\ %{}) do
    delivery!(w, extra)
    started = start!(w)
    %{started: started, id: to_system!(w, started)}
  end

  describe "the notice of the phase" do
    test "XP3 goes to the system whatever notifies says, with the three links and the code", %{
      w: w
    } do
      %{id: id} = at_system(w)
      run(w)

      assert [notice] = notices(w)
      assert notice["url"] == "https://extsys_a.example.com/hook"
      assert notice["event"]["name"] == "work.created"
      actions = notice["actions"]
      assert actions["work_id"] == id
      assert actions["approval_required"] == false
      assert actions["expires_at"] == "2026-12-17T10:00:00Z"

      for name <- ~w(note close block) do
        assert actions[name] == %{
                 "method" => "PUT",
                 "url" => "https://tejente.example.com/external/phase/#{name}"
               }

        refute actions[name]["url"] =~ actions["code"]
      end

      assert {:ok, network, delivery, _mac} = PhaseCode.parse(actions["code"])
      assert network == w.d.scope.network_id
      assert delivery == notice["id"]
    end

    test "XP3 is one with the notice of notifies for the same event, and only it has links", %{
      w: w
    } do
      at_system(w, %{notifies: [asks("extsys_a", ["work.created", "case.advanced"])]})
      run(w)

      # work.created twice: that of the phase of a person before, and one for the phase of the system
      assert ["case.advanced", "work.created", "work.created"] =
               notices(w) |> Enum.map(& &1["event"]["name"]) |> Enum.sort()

      assert [%{"event" => %{"name" => "work.created", "phase" => "build"}}] = with_actions(w)
    end

    test "XP3 another system and the notices of another phase carry no link nor code", %{w: w} do
      everything = ["case.started", "case.advanced", "work.created", "work.closed"]
      %{id: id} = at_system(w, %{notifies: [asks("extsys_b", everything)]})
      run(w)
      [%{"actions" => %{"code" => code}}] = with_actions(w)

      others = Enum.filter(Sender.sent(w.env), &(&1.url =~ "extsys_b"))
      assert length(others) >= 3

      for %{body: body} <- others do
        refute body =~ code
        refute body =~ "external/phase"
        refute body =~ "\"actions\""
      end

      assert work!(w, id).system.id == "extsys_a"
    end

    test "XP8 where the phase needs approval there is no close, and it says so", %{w: w} do
      delivery!(w, %{phases: phases(%{requires_approval: true})})
      to_system!(w, start!(w))
      run(w)

      assert [%{"actions" => actions}] = notices(w)
      assert actions["approval_required"] == true
      refute actions["close"]
      assert actions["note"] && actions["block"]
    end

    test "XP3 says the answers a phase with a question takes", %{w: w} do
      build = %{branches: [%{answer: "yes"}, %{answer: "no"}], next: nil}

      phases = [
        phase("plan", %{person: "pedro"}, %{next: "build"}),
        phase("build", %{system: "extsys_a"}, build)
      ]

      delivery!(w, %{phases: phases})
      to_system!(w, start!(w))
      run(w)

      assert [%{"actions" => %{"close" => %{"branches" => ["yes", "no"]}}}] = notices(w)
    end

    test "XP9 a retry carries the same code, and Send again a new one that ends the old", %{w: w} do
      at_system(w)
      Sender.answer(w.env, {:ok, 500})
      run(w)
      later(w, 120)
      Sender.answer(w.env, {:ok, 204})
      run(w)
      assert [first, second] = Enum.map(with_actions(w), & &1["actions"]["code"])
      assert first == second

      [%{id: delivery}] = rows(w)
      {:ok, _} = Resend.run(w.d, @admin, %{id: "extsys_a", delivery: delivery})
      run(w)
      assert [_, _, third] = Enum.map(with_actions(w), & &1["actions"]["code"])
      assert third != first
    end

    test "XP9 Send again of a notice that was not of the phase carries no link", %{w: w} do
      at_system(w, %{notifies: [asks("extsys_a", ["case.advanced"])]})
      run(w)
      other = Enum.find(rows(w), &(&1.event == "case.advanced"))
      {:ok, _} = Resend.run(w.d, @admin, %{id: "extsys_a", delivery: other.id})
      run(w)

      again = Enum.filter(notices(w), &(&1["id"] == other.id))
      assert length(again) == 2
      refute Enum.any?(again, & &1["actions"])
    end

    test "XP13 the code is in no row, event, history, work nor case", %{w: w} do
      %{id: id, started: started} = at_system(w)
      run(w)
      [%{"actions" => %{"code" => code}}] = with_actions(w)
      {:ok, _, _, mac} = PhaseCode.parse(code)

      kept =
        inspect(
          {Env.db(w.d.scope), work!(w, id), case!(w, started.case_id)},
          limit: :infinity,
          printable_limit: :infinity
        )

      refute kept =~ code
      refute kept =~ Base.url_encode64(mac, padding: false)
    end

    test "XP3 a disabled system gets nothing, and what it got ends", %{w: w} do
      at_system(w)
      {:ok, _} = Disable.run(w.d, @admin, %{id: "extsys_a"})
      run(w)
      assert notices(w) == []
      assert [%{state: :dropped, code_ended_at: %DateTime{}}] = rows(w)
    end

    test "XP3 a notice a release without links marked as delivered is sent again with them", %{
      w: w
    } do
      at_system(w)
      [row] = rows(w)
      old = %{row | state: :delivered, result: :delivered, status: 204, attempts: 1}
      write(w.d, &w.d.deliveries.save(&1, old))

      run(w)
      assert [%{"actions" => %{"code" => _}}] = notices(w)
      assert [%{state: :delivered, first_delivered_at: %DateTime{}}] = rows(w)
    end
  end

  describe "the start of the work" do
    test "XP4 starts when the notice is delivered, by the system, and its time counts from then",
         %{w: w} do
      delivery!(w, %{phases: phases(%{expected_time: "P2D"})})
      id = to_system!(w, start!(w))

      Sender.answer(w.env, {:ok, 500})
      run(w)
      assert work!(w, id).state == :open
      assert work!(w, id)[:expected_at] == nil

      later(w, 3600)
      Sender.answer(w.env, {:ok, 204})
      run(w)
      work = work!(w, id)
      assert work.state == :in_progress
      assert work.expected_at == ~U[2026-12-12 11:00:00.000Z]
      assert %{kind: :state, by: "extsys_a"} = List.last(work.history)
    end

    test "XP4 a work somebody else has is not started by the delivery", %{w: w} do
      %{id: id} = at_system(w)
      cmd = %{request_id: Fixture.req(), id: id, assign: ["pedro"]}
      {:ok, _} = Works.Update.run(w.d, "marta", cmd, key("marta"))
      run(w)

      assert work!(w, id).state == :open
      assert [notice] = notices(w)
      refute notice["actions"]
    end
  end

  test "XP3 nothing is queued for the phase of a system that is pending", %{w: w} do
    delivery!(w)
    started = start!(w)
    system!(w, "extsys_a", pending: true)
    {:ok, %{case: %{stalled: %{}}}} = close(w, "pedro", started.work_id)
    assert rows(w) == []
  end
end
