defmodule Tejente.Knowledge.SystemPhaseReviewTest do
  # XP (SPRINT-150 review, ADR-143): what the review of the phases of a system asked to hold.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.NoticesWorld,
    only: [approve!: 2, key: 1, revise: 3, start!: 1]

  import Tejente.Knowledge.Test.SystemPhaseWorld

  alias Tejente.Knowledge.Cases.Application.Upgrade
  alias Tejente.Knowledge.ExternalSystems.Application.{Answer, Deliver, Disable, Resend}
  alias Tejente.Knowledge.Follows.Application.Subscribe
  alias Tejente.Knowledge.Shared.Application.PhaseActor
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory.{Administrators, Clock, Env, OMap, Sender}
  alias Tejente.Knowledge.Work.Application, as: Works
  alias Tejente.Shared.Actor

  @at ~U[2026-12-10 10:00:00.000Z]
  @admin %Actor{id: "user-1", kind: :user}

  defp setup_world(opts \\ []) do
    w = world(opts)
    Clock.set(w.env, @at)
    Administrators.add(w.env, "user-1", "marta", "marta@acme.example")
    Sender.answer(w.env, {:ok, 204})
    w
  end

  defp no_mail do
    Enum.map(Fixture.areas(), fn
      %{id: "projects"} = a -> %{a | policy: %{a.policy | forbidden_data: ["email"]}}
      a -> a
    end)
  end

  defp at_system(w, extra \\ %{}) do
    workflow = delivery!(w, extra)
    started = start!(w)
    %{workflow: workflow, started: started, id: to_system!(w, started)}
  end

  defp run(w), do: {:ok, _} = Deliver.run(w.d)

  defp handoffs(w, id) do
    Env.db(w.d.scope).handoffs |> OMap.values() |> Enum.filter(&(&1.anchor.id == id))
  end

  defp notes(w, id), do: w.d.work_notes.page(w.d.scope, id, nil, 100)

  describe "what a system sends" do
    test "XP5 forbidden data split by a NUL is refused in every text" do
      w = setup_world(areas: no_mail())
      %{id: id} = at_system(w)
      code = code!(w)
      mail = "bob@\0acme.example"

      for {action, cmd} <- [
            note: %{text: mail},
            close: %{reason: mail},
            close: %{reason: "ok", note: mail},
            block: %{reason: mail}
          ] do
        assert {:error, %{code: :forbidden_data}} = Answer.run(w.d, action, code, cmd)
      end

      assert notes(w, id) == []
      assert work!(w, id).state == :in_progress
    end

    test "XP5 a NUL is taken out of the id and the branch as of the texts" do
      w = setup_world()
      asks = %{branches: [%{answer: "yes"}, %{answer: "no", to: "plan2"}], next: nil}
      build = phase("build", %{system: "extsys_a"}, asks)

      phases = [
        phase("plan", %{person: "pedro"}, %{next: "build"}),
        build,
        phase("plan2", %{person: "pedro"})
      ]

      %{id: id} = at_system(w, %{phases: phases})
      code = code!(w)

      {:ok, _} = Answer.run(w.d, :note, code, %{text: "a", id: "run-1"})
      {:ok, _} = Answer.run(w.d, :note, code, %{text: "a\0", id: "run\0-1"})
      assert length(notes(w, id)) == 1

      assert {:error, %{code: :reason_required}} =
               Answer.run(w.d, :close, code, %{reason: "\0", branch: "yes"})

      assert {:ok, %{work: :done}} =
               Answer.run(w.d, :close, code, %{reason: "Built\0.", branch: "ye\0s"})

      assert work!(w, id).result.reason == "Built."
    end

    test "XP5 an id has 100 characters at most, not bytes" do
      w = setup_world()
      at_system(w)
      code = code!(w)

      assert {:ok, _} = Answer.run(w.d, :note, code, %{text: "a", id: String.duplicate("ñ", 100)})

      assert {:error, %{code: :invalid_input}} =
               Answer.run(w.d, :note, code, %{text: "a", id: String.duplicate("ñ", 101)})
    end

    test "XP8 it is no actor: an id of a kind of its own that holds nothing" do
      w = setup_world()

      assert PhaseActor.of("extsys_a") ==
               %{id: "extsys_a", kind: :external_system, roles: []}

      refute w.d.access.can_decide?(w.d.scope, PhaseActor.of("extsys_a"), "projects", "approve")
    end

    # records who `Answer` says is closing or blocking, and does what the real one does
    defmodule Recorded do
      alias Tejente.Knowledge.Cases.Application.Closing

      defdelegate check!(d, work, outcome, cmd, opts), to: Closing
      defdelegate check_block!(d, work, opts), to: Closing
      defdelegate record(d, work, outcome, actor_id, at), to: Closing
      defdelegate after_close(d, actor_id, result, request_id, opts), to: Closing
      defdelegate asks(d, work), to: Closing

      def advance(d, ctx, tx, work, cmd) do
        send(self(), {:acts_as, ctx.actor})
        Closing.advance(d, ctx, tx, work, cmd)
      end

      def blocked(d, ctx, tx, work, reason) do
        send(self(), {:acts_as, ctx.actor})
        Closing.blocked(d, ctx, tx, work, reason)
      end
    end

    test "XP8 it is no actor: what Answer closes and blocks, it does as that and nothing more" do
      for {action, outcome} <- [close: :done, block: :blocked] do
        w = setup_world()
        %{id: id} = at_system(w)
        code = code!(w)
        d = %{w.d | closing: Recorded}

        {:ok, _} = Answer.run(d, action, code, %{reason: "r"})

        assert_received {:acts_as, actor}
        assert actor == PhaseActor.of("extsys_a")

        said = Enum.filter(Fixture.db(w).events, &(&1.stream == "work:" <> id))
        assert List.last(said).actor == "extsys_a"
        assert %{by: "extsys_a"} = List.last(work!(w, id).history)
        assert work!(w, id).state in [outcome, :obsolete]
      end
    end
  end

  describe "Send again of a notice the case left behind" do
    test "XP12 does not end the code of who has the phase now" do
      w = setup_world()
      %{workflow: workflow, started: started} = at_system(w)
      # not delivered, so the work is not started and the upgrade moves it
      Sender.answer(w.env, {:ok, 500})
      run(w)
      [%{id: old} | _] = w.d.deliveries.recent(w.d.scope, "extsys_a", 1)

      second = phases() |> List.update_at(1, &%{&1 | responsible: %{system: "extsys_b"}})
      {:ok, revised} = revise(w, workflow.workflow_id, %{phases: second})
      approve!(w, revised.version_id)

      {:ok, _} =
        Upgrade.run(
          w.d,
          "marta",
          %{request_id: Fixture.req(), id: started.case_id},
          key("marta")
        )

      Sender.answer(w.env, {:ok, 204})
      code = code!(w)
      assert {:ok, _} = Answer.run(w.d, :note, code, %{text: "before"})
      {:ok, _} = Resend.run(w.d, @admin, %{id: "extsys_a", delivery: old})

      assert {:ok, _} = Answer.run(w.d, :note, code, %{text: "a"})
    end
  end

  describe "a work of a system that waited for another" do
    defp waiting!(w, id) do
      {:ok, %{work_id: other}} =
        Works.Create.run(w.d, "marta", %{
          request_id: Fixture.req(),
          area: "projects",
          title: "Permit",
          assignees: ["pedro"]
        })

      cmd = %{request_id: Fixture.req(), id: id, add_depends_on: [other]}
      {:ok, _} = Works.Update.run(w.d, "marta", cmd, key("marta"))
      other
    end

    test "XP4 goes on when the other closes and its notice was delivered, told to nobody" do
      w = setup_world()
      %{id: id} = at_system(w)
      other = waiting!(w, id)
      code = code!(w)
      assert work!(w, id).state == :open

      {:ok, _} = close(w, "pedro", other)

      assert work!(w, id).state == :in_progress
      assert handoffs(w, id) == []
      assert {:ok, %{work: :done}} = Answer.run(w.d, :close, code, %{reason: "Built."})
    end

    test "XP4 does not go on when its system was disabled meanwhile" do
      w = setup_world()
      %{id: id} = at_system(w)
      other = waiting!(w, id)
      code!(w)
      {:ok, _} = Disable.run(w.d, @admin, %{id: "extsys_a"})

      {:ok, _} = close(w, "pedro", other)

      assert work!(w, id).state == :open
    end

    test "XP4 does not go on when its code has ended" do
      w = setup_world()
      %{id: id} = at_system(w)
      other = waiting!(w, id)
      code!(w)
      Clock.set(w.env, DateTime.add(@at, 7, :day))

      {:ok, _} = close(w, "pedro", other)

      assert work!(w, id).state == :open
    end

    # assigns the system's work just before the first lock taken once the other work is done
    defmodule Raced do
      def in_area(scope, area, fun) do
        with {race, now?} <- Process.get(:race), true <- now?.() do
          Process.delete(:race)
          race.()
        end

        Tejente.Knowledge.Test.InMemory.UnitOfWork.in_area(scope, area, fun)
      end

      defdelegate in_areas(scope, areas, fun), to: Tejente.Knowledge.Test.InMemory.UnitOfWork
    end

    test "XP4 somebody given it just before it is freed is told it is free" do
      w = setup_world()
      %{id: id} = at_system(w)
      other = waiting!(w, id)

      assign = fn ->
        cmd = %{request_id: Fixture.req(), id: id, assign: ["pedro"]}
        {:ok, _} = Works.Update.run(w.d, "marta", cmd, key("marta"))
      end

      Process.put(:race, {assign, fn -> work!(w, other).state == :done end})
      {:ok, _} = close(%{w | d: %{w.d | uow: Raced}}, "pedro", other)

      assert work!(w, id).assignees == ["pedro"]

      assert Enum.any?(handoffs(w, id), fn h ->
               h.to == "pedro" and hd(h.messages).text =~ "Ya no espera"
             end)
    end

    test "XP4 freed before its notice is delivered it starts with the delivery, told to nobody" do
      w = setup_world()
      %{id: id} = at_system(w)
      other = waiting!(w, id)

      {:ok, _} = close(w, "pedro", other)
      assert work!(w, id).state == :open
      assert handoffs(w, id) == []

      run(w)
      assert work!(w, id).state == :in_progress
    end
  end

  describe "the mail of who follows the workflow" do
    test "XP2 names the system that has the work of the phase" do
      w = setup_world()
      delivery!(w)

      {:ok, _} =
        Subscribe.run(w.d, "marta", %{
          request_id: Fixture.req(),
          area: "projects",
          events: [%{event: "case.advanced"}]
        })

      to_system!(w, start!(w))

      assert [%{data: data}] = w.d.follows.waiting(w.d.scope, "marta", 10)
      assert data.system == "Builder"
    end
  end
end
