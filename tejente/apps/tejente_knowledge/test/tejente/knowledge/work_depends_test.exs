defmodule Tejente.Knowledge.WorkDependsTest do
  @moduledoc """
  WK30–WK39 (SPRINT-144): a work that waits for others is not offered nor started, and tells once when it is
  free or will never be. `secret` is an area only marta sees.
  """
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture, only: [req: 0]

  alias Tejente.Knowledge.Handoffs.Application.{Acknowledge, Inbox, Reply, Send}
  alias Tejente.Knowledge.History.Application.ListEvents
  alias Tejente.Knowledge.Pending.Application.{ApplyChanges, Pending, Sources}
  alias Tejente.Knowledge.Shared.Domain.Area
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory.{Env, TrayStore, UnitOfWork}

  alias Tejente.Knowledge.Work.Application.{
    Close,
    Create,
    Get,
    NotifyDependencies,
    Search,
    Update
  }

  @agent %{key: "agent-a", key_id: "k-a", available: ["k-a", "k-b"]}
  @other %{key: "agent-b", key_id: "k-b", available: ["k-a", "k-b"]}
  @muse %{key: "muse", key_id: "k-muse"}
  @all Enum.map(Sources.all(), & &1.permission())
  @at ~U[2026-12-10 10:00:00.000Z]

  defp world do
    secret = %Area{
      id: "secret",
      owner: "role:partner",
      policy: Fixture.policy(level: :open, default_visibility: "role:partner")
    }

    # a second holder of the site manager's role
    actors = Fixture.actors() ++ [%{id: "beto", kind: :person, roles: ["role:site-manager"]}]
    w = Fixture.setup(areas: Fixture.areas() ++ [secret], actors: actors, now: @at)
    %{w | d: %{w.d | trays: TrayStore}}
  end

  defp later(w, minutes), do: Env.update(w.env, &%{&1 | clock: DateTime.add(@at, minutes * 60)})

  defp create(w, fields, actor \\ "pedro", opts \\ @muse) do
    cmd = Map.merge(%{request_id: req(), area: "projects", title: "Tarea"}, Map.new(fields))
    Create.run(w.d, actor, cmd, opts)
  end

  defp work!(w, title, fields \\ %{}, actor \\ "pedro") do
    {:ok, %{work_id: id}} = create(w, Map.put(Map.new(fields), :title, title), actor)
    id
  end

  defp update(w, id, fields, actor \\ "pedro", opts \\ @muse),
    do: Update.run(w.d, actor, Map.merge(%{request_id: req(), id: id}, Map.new(fields)), opts)

  defp close(w, id, outcome, actor, opts \\ @muse) do
    cmd = %{request_id: req(), id: id, outcome: outcome, reason: "Porque sí"}
    Close.run(w.d, actor, cmd, opts)
  end

  defp close!(w, id, outcome \\ :done, actor \\ "pedro") do
    {:ok, _} = close(w, id, outcome, actor)
  end

  defp get!(w, id, actor \\ "pedro") do
    {:ok, work} = Get.run(w.d, actor, %{id: id})
    work
  end

  defp search!(w, cmd \\ %{}, actor \\ "pedro") do
    {:ok, %{works: works}} = Search.run(w.d, actor, Map.put_new(cmd, :limit, 100))
    works
  end

  # every handoff of `actor` about the work, as the inbox gives them, oldest first
  defp inbox(w, actor, id) do
    {:ok, %{handoffs: handoffs}} = Inbox.run(w.d, actor, %{limit: 100}, @agent)

    handoffs
    |> Enum.filter(&(&1.anchor.id == id))
    |> Enum.sort_by(&{DateTime.to_unix(&1.created_at, :microsecond), &1.handoff_id})
  end

  defp text(handoff), do: hd(handoff.messages).text

  defp free(w, actor, id),
    do: Enum.filter(inbox(w, actor, id), &(text(&1) =~ "Ya puedes empezar"))

  defp stuck(w, actor, id), do: Enum.filter(inbox(w, actor, id), &(text(&1) =~ "No se puede"))

  defp ack(w, actor, handoff, opts \\ @agent),
    do: Acknowledge.run(w.d, actor, %{request_id: req(), handoff_id: handoff.handoff_id}, opts)

  defp sweep(w), do: NotifyDependencies.run(w.d)

  defp pending(w, actor, key \\ @agent) do
    {:ok, %{groups: groups}} =
      Pending.run(w.d, actor, %{}, Map.put(key, :permissions, @all))

    for group <- groups, item <- group.items, do: item
  end

  defp works_pending(w, actor), do: for(%{type: :work, id: id} <- pending(w, actor), do: id)

  # the first call of a key asks for its tray; the process builds it
  defp with_tray(w, actor) do
    pending(w, actor)
    apply!(w)
  end

  defp apply!(w) do
    {:ok, %{failed: []}} = ApplyChanges.run(w.d)
    w
  end

  defp tray(w), do: w.d.scope |> TrayStore.items(@agent.key_id) |> Enum.map(&{&1.type, &1.id})

  defp events(w, type), do: Enum.filter(Env.db(w.d.scope).events, &(&1.type == type))

  # "Publish" depends on "Legal" and "Photos", and is ana's
  defp publish(w, fields \\ %{}) do
    legal = work!(w, "Textos legales")
    photos = work!(w, "Fotos")

    id =
      work!(
        w,
        "Publicar la web",
        Map.merge(%{assignees: ["ana"], depends_on: [legal, photos]}, fields)
      )

    %{id: id, legal: legal, photos: photos}
  end

  describe "declaring (WK30)" do
    test "WK30 a work waits for its dependencies and get, search and dependents say it" do
      w = world()
      %{id: id, legal: legal, photos: photos} = publish(w)

      assert %{
               state: :open,
               waiting: true,
               depends_on: [
                 %{id: ^legal, title: "Textos legales", state: :open},
                 %{id: ^photos, title: "Fotos", state: :open}
               ],
               dependents: []
             } = get!(w, id)

      assert %{waiting: false, dependents: [%{id: ^id, title: "Publicar la web", state: :open}]} =
               get!(w, legal)

      refute Map.has_key?(get!(w, id), :waiting_on_hidden)
      assert [%{waiting: true}] = Enum.filter(search!(w), &(&1.id == id))
      assert search!(w, %{waiting: true}) |> Enum.map(& &1.id) == [id]

      assert search!(w, %{waiting: false}) |> Enum.map(& &1.id) |> Enum.sort() ==
               Enum.sort([legal, photos])
    end

    test "WK30 a work with no dependencies answers as before, with nothing to wait for" do
      w = world()
      id = work!(w, "Sola", %{assignees: ["ana"]})

      assert %{waiting: false, depends_on: [], dependents: [], state: :open} = view = get!(w, id)
      refute Map.has_key?(view, :waiting_on_hidden)
      assert [%{kind: :created}, %{kind: :assigned}] = view.history
      assert [%{text: text}] = hd(inbox(w, "ana", id) |> Enum.map(& &1.messages))
      refute text =~ "espera"
      assert works_pending(w, "ana") == [id]
      assert {:ok, _} = ack(w, "ana", hd(inbox(w, "ana", id)))
      assert %{state: :in_progress, claim: %{agent: "agent-a"}} = get!(w, id)
      assert events(w, "WorkDependenciesChanged") == []
      assert events(w, "WorkUnblocked") == []
    end

    test "WK30 who changes the work adds and takes off dependencies and the history says who and when" do
      w = world()
      legal = work!(w, "Textos")
      id = work!(w, "Publicar", %{assignees: ["ana"]})
      later(w, 5)

      assert {:ok, %{changed: [:depends_on]}} =
               update(w, id, %{add_depends_on: [legal]}, "ana")

      later(w, 9)
      assert {:ok, %{changed: [:depends_on]}} = update(w, id, %{remove_depends_on: [legal]})
      at = &DateTime.add(@at, &1 * 60)

      assert [
               _created,
               _assigned,
               %{kind: :dependency_added, by: "ana", detail: %{id: ^legal}, at: added},
               %{kind: :dependency_removed, by: "pedro", detail: %{id: ^legal}, at: removed}
             ] = get!(w, id).history

      assert added == at.(5)
      assert removed == at.(9)
      assert length(events(w, "WorkDependenciesChanged")) == 2

      assert {:error, %{code: :forbidden}} = update(w, id, %{add_depends_on: [legal]}, "luis")
    end

    test "WK30 adding what is there or taking off what is not changes nothing" do
      w = world()
      %{id: id, legal: legal} = publish(w)
      other = work!(w, "Otra")

      assert {:ok, %{changed: []}} = update(w, id, %{add_depends_on: [legal]})
      assert {:ok, %{changed: []}} = update(w, id, %{remove_depends_on: [other, "work_nope"]})

      assert {:error, %{code: :invalid_input, details: %{reason_without_change: true}}} =
               update(w, id, %{add_depends_on: [legal], reason: "por nada"})
    end

    test "WK30 a closed work takes no change of dependencies, and keeps them readable" do
      w = world()
      %{id: id, legal: legal} = publish(w)
      close!(w, id)

      assert %{state: :done, waiting: false, depends_on: [%{id: ^legal}, _]} = get!(w, id)

      for change <- [%{add_depends_on: [work!(w, "Otra")]}, %{remove_depends_on: [legal]}],
          do: assert({:error, %{code: :invalid_transition}} = update(w, id, change))
    end

    test "WK30 a work in progress or blocked keeps its state when a dependency is added" do
      w = world()
      legal = work!(w, "Textos")

      for moves <- [[:in_progress], [:in_progress, :blocked]] do
        id = work!(w, "Publicar", %{assignees: ["ana"]})

        for state <- moves,
            do: {:ok, _} = update(w, id, %{state: state, reason: "x"}, "ana", @agent)

        assert {:ok, _} = update(w, id, %{add_depends_on: [legal]}, "ana", @agent)
        state = List.last(moves)
        assert %{state: ^state, waiting: false, depends_on: [%{id: ^legal}]} = get!(w, id)
      end
    end

    test "WK31 itself, a work already rejected or obsolete and the 21st are refused" do
      w = world()
      id = work!(w, "Publicar")

      assert {:error, %{code: :invalid_input, message: "A work cannot depend on itself"}} =
               update(w, id, %{add_depends_on: [id]})

      for outcome <- [:rejected, :obsolete] do
        ended = work!(w, "Fin")
        close!(w, ended, outcome)

        for attempt <- [
              update(w, id, %{add_depends_on: [ended]}),
              create(w, %{depends_on: [ended]})
            ] do
          assert {:error, %{code: :invalid_input, message: message}} = attempt
          assert message =~ "is #{outcome}: a work cannot wait for it"
        end
      end

      done = work!(w, "Hecha")
      close!(w, done)
      assert {:ok, _} = update(w, id, %{add_depends_on: [done]})
      assert %{waiting: false, depends_on: [%{state: :done}]} = get!(w, id)

      many = for n <- 1..21, do: work!(w, "D#{n}")

      assert {:error, %{code: :invalid_input, message: "At most 20 dependencies per work"}} =
               create(w, %{depends_on: many})

      assert {:ok, _} = update(w, id, %{add_depends_on: Enum.take(many, 19)})

      assert {:error, %{code: :invalid_input, message: "At most 20 dependencies per work"}} =
               update(w, id, %{add_depends_on: [List.last(many)]})

      # taking one off in the same call makes room
      assert {:ok, _} =
               update(w, id, %{add_depends_on: [List.last(many)], remove_depends_on: [done]})

      assert length(get!(w, id).depends_on) == 20
    end

    test "WK31 a circle is refused with its path and leaves the work as it was" do
      w = world()
      a = work!(w, "A")
      b = work!(w, "B", %{depends_on: []})
      c = work!(w, "C", %{depends_on: [a]})
      {:ok, _} = update(w, b, %{add_depends_on: [c]})

      assert {:error, %{code: :dependency_circle, message: message}} =
               update(w, a, %{add_depends_on: [b], title: "Otro"})

      assert message =~
               ~s|"A" (#{a}) -> "B" (#{b}) -> "C" (#{c}) -> "A" (#{a})|

      assert %{title: "A", depends_on: []} = get!(w, a)

      # not one once the edge that closed it is taken off
      {:ok, _} = update(w, b, %{remove_depends_on: [c]})
      assert {:ok, _} = update(w, a, %{add_depends_on: [b]})
    end

    test "WK31 the same requestId changes nothing twice" do
      w = world()
      legal = work!(w, "Textos")
      id = work!(w, "Publicar")
      add = %{request_id: "once", id: id, add_depends_on: [legal]}

      assert {:ok, first} = Update.run(w.d, "pedro", add, @muse)
      assert {:ok, ^first} = Update.run(w.d, "pedro", add, @muse)
      assert length(get!(w, id).history) == 2

      cmd = %{request_id: "born", area: "projects", title: "Nueva", depends_on: [legal]}
      assert {:ok, %{work_id: new}} = Create.run(w.d, "pedro", cmd, @muse)
      assert {:ok, %{work_id: ^new}} = Create.run(w.d, "pedro", cmd, @muse)
      assert length(get!(w, new).depends_on) == 1
    end

    test "WK32 a hidden and a missing work get the same answer, and forged values never raise" do
      w = world()
      hidden = work!(w, "Secreto", %{area: "secret"}, "marta")
      id = work!(w, "Publicar")

      answers =
        for target <- [hidden, "work_nope", "work\0" <> hidden, hidden <> "\0"] do
          [
            update(w, id, %{add_depends_on: [target]}),
            create(w, %{depends_on: [target]})
          ]
          |> Enum.map(fn {:error, %{code: code, message: message}} ->
            {code, String.replace(message, target, "?")}
          end)
        end

      assert [[{:not_found, "Work ? not found"}, {:not_found, "Work ? not found"}]] =
               Enum.uniq(answers)

      for forged <- [[%{}], [1], [nil], [["x"]]] do
        assert {:error, %{code: :invalid_input}} = update(w, id, %{add_depends_on: forged})
        assert {:error, %{code: :invalid_input}} = create(w, %{depends_on: forged})
      end
    end

    test "WK32 who cannot see the waiting work gets the answer of a missing one" do
      w = world()
      legal = work!(w, "Textos")
      hidden = work!(w, "Secreto", %{area: "secret"}, "marta")

      for id <- [hidden, "work_nope"] do
        assert {:error, %{code: :not_found}} = update(w, id, %{add_depends_on: [legal]})
        assert {:error, %{code: :not_found}} = update(w, id, %{remove_depends_on: [legal]})
      end
    end
  end

  describe "starting (WK33)" do
    test "WK33 a key is refused with what it waits for, and startAnyway starts it and says so" do
      w = world()
      %{id: id, legal: legal} = publish(w)

      assert {:error, %{code: :work_waiting, message: message}} =
               update(w, id, %{state: :in_progress}, "ana", @agent)

      assert message =~ ~s|"Textos legales" (#{legal})|
      assert message =~ "startAnyway"
      assert %{state: :open, claim: nil} = get!(w, id)
      later(w, 1)

      assert {:ok, %{changed: [:state]}} =
               update(w, id, %{state: :in_progress, start_anyway: true}, "ana", @agent)

      view = get!(w, id)
      assert %{state: :in_progress, waiting: false, claim: %{agent: "agent-a"}} = view
      assert %{kind: :state, detail: %{anyway: true}} = List.last(view.history)

      # the lease still applies
      assert {:error, %{code: :work_claimed}} =
               update(w, id, %{state: :in_progress, start_anyway: true}, "ana", @other)
    end

    test "WK33 startAnyway does not pass over the agent the work is given to" do
      w = world()
      %{id: id} = publish(w, %{agent: %{id: "k-b", name: "agent-b"}})

      assert {:error, %{code: :work_reserved}} =
               update(w, id, %{state: :in_progress, start_anyway: true}, "ana", @agent)
    end

    test "WK33 the person on the web starts a waiting work as before" do
      w = world()
      %{id: id} = publish(w)

      assert {:ok, _} = update(w, id, %{state: :in_progress}, "ana", %{decide: false})
      assert %{state: :in_progress} = get!(w, id)
    end

    test "WK33 a call that adds a dependency and starts is refused, one that takes the last off starts" do
      w = world()
      legal = work!(w, "Textos")
      id = work!(w, "Publicar", %{assignees: ["ana"]})

      assert {:error, %{code: :work_waiting}} =
               update(w, id, %{state: :in_progress, add_depends_on: [legal]}, "ana", @agent)

      assert %{depends_on: [], state: :open} = get!(w, id)
      {:ok, _} = update(w, id, %{add_depends_on: [legal]})

      assert {:ok, _} =
               update(w, id, %{state: :in_progress, remove_depends_on: [legal]}, "ana", @agent)

      # started by the call that freed it: nobody is told it is free
      assert free(w, "ana", id) == []
      assert {:ok, %{told: []}} = sweep(w)
    end

    test "WK33 the holder of the role takes a waiting work only with startAnyway" do
      w = world()
      legal = work!(w, "Textos")
      role = "role:employee"
      id = work!(w, "De rol", %{depends_on: [legal]})
      make_role_work(w, id, role)

      assert {:error, %{code: :work_waiting}} =
               update(w, id, %{state: :in_progress}, "pedro", @agent)

      assert %{assignees: [], state: :open} = get!(w, id)

      assert {:ok, _} =
               update(w, id, %{state: :in_progress, start_anyway: true}, "pedro", @agent)

      assert %{assignees: ["pedro"], state: :in_progress} = get!(w, id)
    end
  end

  # a work for a role, as a phase of a case makes it
  defp make_role_work(w, id, role) do
    work = w.d.work.get(w.d.scope, id)

    w.d.uow.in_area(w.d.scope, work.area, fn tx ->
      :ok = w.d.work.save(tx, %{work | role: role, assignees: []})
    end)
  end

  describe "pending and acknowledging (WK34)" do
    test "WK34 pending does not offer a waiting work, also from the tray, and offers it once free" do
      w = world() |> with_tray("ana")
      %{id: id, legal: legal, photos: photos} = publish(w)
      apply!(w)

      assert works_pending(w, "ana") == []
      refute {:work, id} in tray(w)
      # the assignment is there as a notice
      assert [%{type: :handoff, closes_with: %{tool: "handoff", action: "ack"}}] =
               pending(w, "ana")

      assert [%{messages: [%{text: said}]}] = inbox(w, "ana", id)
      assert said =~ "espera a otros trabajos"

      close!(w, legal)
      apply!(w)
      assert works_pending(w, "ana") == []

      close!(w, photos)
      apply!(w)
      assert {:work, id} in tray(w)
      # one item: the work covers the assignment and the notice that it is free
      assert [%{type: :work, id: ^id, urgency: :blocks, closes_with: %{tool: "handoff"}}] =
               pending(w, "ana")
    end

    test "WK34 the tray drops a work when a dependency is added and takes it back when it is taken off" do
      w = world()
      legal = work!(w, "Textos")
      id = work!(w, "Publicar", %{assignees: ["ana"]})
      w = with_tray(w, "ana")
      assert {:work, id} in tray(w)

      {:ok, _} = update(w, id, %{add_depends_on: [legal]})
      apply!(w)
      refute {:work, id} in tray(w)

      {:ok, _} = update(w, id, %{remove_depends_on: [legal]})
      apply!(w)
      assert {:work, id} in tray(w)
    end

    test "WK34 the holders of the role of a waiting work are not offered it" do
      w = world()
      legal = work!(w, "Textos")
      id = work!(w, "De rol", %{depends_on: [legal]})
      make_role_work(w, id, "role:employee")

      assert works_pending(w, "pedro") == []
      w = with_tray(w, "pedro")
      refute {:work, id} in tray(w)

      close!(w, legal)
      apply!(w)
      assert {:work, id} in tray(w)
      assert works_pending(w, "pedro") == [id]

      # the notice to the role claims it
      assert [notice] = free(w, "pedro", id)
      assert {:ok, _} = ack(w, "pedro", notice)

      assert %{state: :in_progress, assignees: ["pedro"], claim: %{agent: "agent-a"}} =
               get!(w, id)
    end

    test "WK34 acknowledging any handoff about a waiting work neither starts nor claims it" do
      w = world()
      %{id: id} = publish(w)

      {:ok, _} =
        Send.run(w.d, "pedro", %{request_id: req(), to: "ana", work_id: id, text: "Mira"}, @muse)

      for handoff <- inbox(w, "ana", id), do: assert({:ok, _} = ack(w, "ana", handoff))
      assert %{state: :open, claim: nil} = view = get!(w, id)
      refute Enum.any?(view.history, &(&1.kind == :state))
    end

    test "WK34 acknowledging the notice that it is free starts and claims it" do
      w = world()
      %{id: id, legal: legal, photos: photos} = publish(w)
      close!(w, legal)
      close!(w, photos)

      assert [notice] = free(w, "ana", id)
      assert %{from: "system", from_system: true} = notice
      assert {:ok, _} = ack(w, "ana", notice)
      assert %{state: :in_progress, claim: %{agent: "agent-a", by: "ana"}} = get!(w, id)
    end

    test "WK34 the notice of the network cannot be answered and says why of a work" do
      w = world()
      %{id: id, legal: legal} = publish(w)
      close!(w, legal, :rejected)
      assert [notice] = stuck(w, "ana", id)

      assert {:error, %{code: :not_answerable, message: message}} =
               Reply.run(
                 w.d,
                 "ana",
                 %{request_id: req(), handoff_id: notice.handoff_id, text: "?"},
                 @agent
               )

      refute message =~ "skill"
    end
  end

  describe "free (WK35)" do
    test "WK35 waits after the first is done and is free after the second, with one handoff" do
      w = world()

      %{id: id, legal: legal, photos: photos} =
        publish(w, %{agent: %{id: "k-a", name: "agent-a"}})

      close!(w, legal)
      assert %{waiting: true} = get!(w, id)
      assert free(w, "ana", id) == []
      assert events(w, "WorkUnblocked") == []

      close!(w, photos)
      assert %{waiting: false, state: :open} = get!(w, id)
      assert [%{agent: "agent-a"} = notice] = free(w, "ana", id)
      assert text(notice) =~ "Publicar la web"
      assert [%{stream: "work:" <> ^id, data: data}] = events(w, "WorkUnblocked")
      refute inspect(data) =~ legal

      assert {:ok, %{told: []}} = sweep(w)
      assert length(free(w, "ana", id)) == 1
    end

    test "WK35 for a role work with nobody the role is told, and with neither the author" do
      w = world()
      legal = work!(w, "Textos")
      by_role = work!(w, "De rol", %{depends_on: [legal]})
      make_role_work(w, by_role, "role:employee")
      nobody = work!(w, "De nadie", %{depends_on: [legal]}, "ana")
      close!(w, legal)

      assert [%{to: "role:employee"}] = free(w, "pedro", by_role)
      assert [%{to: "ana"} = notice] = inbox(w, "ana", nobody)
      assert text(notice) =~ "Ya no espera a ningún otro trabajo"
    end

    test "WK35 taking off the last pending dependency frees it and does not tell who did it" do
      w = world()
      %{id: id, legal: legal, photos: photos} = publish(w, %{assignees: ["ana", "luis"]})
      close!(w, legal)

      assert {:ok, _} = update(w, id, %{remove_depends_on: [photos]}, "ana", @agent)
      assert %{waiting: false} = get!(w, id)
      assert free(w, "ana", id) == []
      assert [_] = free(w, "luis", id)
      assert {:ok, %{told: []}} = sweep(w)
      assert free(w, "ana", id) == []
      assert [_] = events(w, "WorkUnblocked")
    end

    test "WK35 who took off one that was not the last is told when the other is done" do
      w = world()
      %{id: id, legal: legal, photos: photos} = publish(w)
      {:ok, _} = update(w, id, %{remove_depends_on: [photos]}, "ana", @agent)
      assert free(w, "ana", id) == []
      close!(w, legal)
      assert [_] = free(w, "ana", id)
    end

    test "WK35 a work started or closed gets no notice, also when it goes back to open later" do
      w = world()
      %{id: id, legal: legal, photos: photos} = publish(w)
      {:ok, _} = update(w, id, %{state: :in_progress, start_anyway: true}, "ana", @agent)
      close!(w, legal)
      close!(w, photos)
      {:ok, _} = update(w, id, %{state: :open}, "ana", @agent)
      assert {:ok, %{told: []}} = sweep(w)
      assert free(w, "ana", id) == []

      closed = publish(w)
      close!(w, closed.id)
      # a closed work owes no notice any more
      refute Enum.any?(w.d.dependencies.of_works(w.d.scope, [closed.id]), & &1.owes_free)
      close!(w, closed.legal)
      close!(w, closed.photos)
      assert {:ok, %{told: []}} = sweep(w)
      assert free(w, "ana", closed.id) == []
    end

    test "WK35 is told again each time it goes from waiting to free" do
      w = world()
      %{id: id, legal: legal, photos: photos} = publish(w)
      close!(w, legal)
      close!(w, photos)
      later(w, 1)

      more = work!(w, "Más")
      {:ok, _} = update(w, id, %{add_depends_on: [more]})
      close!(w, more)
      assert [_, _] = free(w, "ana", id)

      # one that is already done does not make it wait, so it tells nothing
      done = work!(w, "Hecha")
      close!(w, done)
      {:ok, _} = update(w, id, %{add_depends_on: [done]})
      {:ok, _} = update(w, id, %{remove_depends_on: [done]})
      assert {:ok, %{told: []}} = sweep(w)
      assert [_, _] = free(w, "ana", id)
    end

    test "PF13 who is told a work is free is read from the configuration of now" do
      w = world()
      %{id: id, legal: legal, photos: photos} = publish(w)
      close!(w, legal)
      cut(w, photos)

      {:ok, %{told: [^id]}} =
        NotifyDependencies.run(Tejente.Knowledge.Test.OldAccess.shared(w.d))

      assert [_] = free(w, "ana", id)
    end

    test "WK36 the periodic process tells what was cut short, and running it again tells nothing" do
      w = world()
      %{id: id, legal: legal, photos: photos} = publish(w)
      close!(w, legal)

      # the closing is saved and the process stops before the notice
      cut(w, photos)
      assert free(w, "ana", id) == []

      assert {:ok, %{told: [^id]}} = sweep(w)
      assert [_] = free(w, "ana", id)
      assert {:ok, %{told: []}} = sweep(w)
      assert [_] = free(w, "ana", id)
      assert [_] = events(w, "WorkUnblocked")
    end
  end

  # a work closed with nothing done after it, as when the process stops
  defp cut(w, id, outcome \\ :done) do
    work = w.d.work.get(w.d.scope, id)

    w.d.uow.in_area(w.d.scope, work.area, fn tx ->
      :ok = w.d.work.save(tx, %{work | state: outcome, closed_at: @at})
    end)
  end

  # what `claim_notice` of another process writes
  defp told_elsewhere(w, id, depends_on, to) do
    w.d.uow.in_area(w.d.scope, "projects", fn tx ->
      [dep] =
        Enum.filter(w.d.dependencies.of_works(tx, [id]), &(&1.depends_on == depends_on))

      :ok = w.d.dependencies.save(tx, %{dep | told_to: dep.told_to ++ [to]})
    end)
  end

  describe "stuck (WK37)" do
    test "WK37 a rejected or obsolete dependency frees nothing and tells each person once" do
      for outcome <- [:rejected, :obsolete] do
        w = world()
        # ana is assignee, pedro the author, marta the owner of projects
        %{id: id, legal: legal} = publish(w)
        close!(w, legal, outcome)

        assert %{waiting: true, state: :open} = get!(w, id)

        for actor <- ~w(ana pedro marta) do
          assert [notice] = stuck(w, actor, id), actor
          assert text(notice) =~ ~s|"Textos legales" (#{legal})|
          assert text(notice) =~ "removeDependsOn"
        end

        assert stuck(w, "luis", id) == []
        assert {:ok, %{told: []}} = sweep(w)
        assert [_] = stuck(w, "ana", id)
        assert events(w, "WorkUnblocked") == []
      end
    end

    test "WK37 who is author, assignee and owner at once is told once" do
      w = world()
      legal = work!(w, "Textos", %{}, "marta")
      id = work!(w, "Publicar", %{assignees: ["marta"], depends_on: [legal]}, "marta")
      close!(w, legal, :rejected, "marta")
      assert [_] = stuck(w, "marta", id)
    end

    test "WK37 the periodic process tells a stuck one cut short, once" do
      w = world()
      %{id: id, legal: legal} = publish(w)
      cut(w, legal, :obsolete)

      assert {:ok, %{told: [^id]}} = sweep(w)
      assert {:ok, %{told: []}} = sweep(w)
      assert [_] = stuck(w, "ana", id)
    end

    test "WK37 taking off the stuck one frees the work" do
      w = world()
      %{id: id, legal: legal, photos: photos} = publish(w)
      close!(w, photos)
      close!(w, legal, :rejected)
      assert free(w, "ana", id) == []

      assert {:ok, _} = update(w, id, %{remove_depends_on: [legal]}, "pedro")
      assert [_] = free(w, "ana", id)
    end
  end

  # a store that loses the write that records what was told, once, as a process that stops there
  defmodule LosesMark do
    @moduledoc false
    alias Tejente.Knowledge.Test.InMemory.DependencyStore, as: Store

    defdelegate of_works(r, ids), to: Store
    defdelegate dependents(r, id), to: Store
    defdelegate waiters(r, ids, limit), to: Store
    defdelegate reachable(r, ids), to: Store
    defdelegate due(r, limit), to: Store

    def save(tx, dep) do
      mark = Process.get(:lose_mark)

      if mark && mark.(dep) do
        Process.delete(:lose_mark)
        raise "stopped before recording what was told"
      end

      Store.save(tx, dep)
    end
  end

  # who reads outside a transaction has not seen yet what another just sent
  defmodule ReadBefore do
    @moduledoc false
    alias Tejente.Knowledge.Shared.Domain.Scope
    alias Tejente.Knowledge.Test.InMemory.Idempotency, as: Store

    def get(%Scope{}, "handoff_send:work_free:" <> _), do: nil
    def get(reader, key), do: Store.get(reader, key)
    defdelegate save(tx, key, result), to: Store
  end

  describe "the notices, said and sent once (WK35, WK37)" do
    test "WK35 the author of a work nobody has is told so, and acknowledging it starts nothing" do
      w = world()
      legal = work!(w, "Textos")
      id = work!(w, "De nadie", %{depends_on: [legal]}, "ana")
      close!(w, legal)

      assert [notice] = inbox(w, "ana", id)
      assert text(notice) =~ "No lo tiene nadie"
      assert text(notice) =~ "work update"
      assert text(notice) =~ "Confirmar este handoff no lo empieza"

      assert {:ok, answer} = ack(w, "ana", notice)
      assert Map.keys(answer) |> Enum.sort() == [:handoff_id, :status]
      assert %{state: :open, claim: nil, assignees: []} = get!(w, id)
    end

    test "WK35 the notice to an assignee promises a start only while it may happen" do
      w = world()
      %{id: id, legal: legal, photos: photos} = publish(w)
      close!(w, legal)
      close!(w, photos)

      assert [notice] = free(w, "ana", id)
      assert text(notice) =~ "si para entonces"
      {:ok, _} = update(w, id, %{unassign: ["ana"]})
      assert {:ok, _} = ack(w, "ana", notice)
      assert %{state: :open, claim: nil} = get!(w, id)
    end

    test "WK35 the notice to a role promises a start only while the role is held" do
      w = world()
      legal = work!(w, "Textos")
      id = work!(w, "De rol", %{depends_on: [legal]})
      make_role_work(w, id, "role:employee")
      close!(w, legal)

      assert [notice] = free(w, "pedro", id)
      assert text(notice) =~ "si para entonces"
      Env.update_net(w.d.scope, &put_in(&1.actors["pedro"].roles, []))
      _ = ack(w, "pedro", notice)
      assert %{state: :open, assignees: []} = get!(w, id)
    end

    test "WK35 the holder who took off the last is not told, the others are and may take it" do
      w = world()
      legal = work!(w, "Textos")
      id = work!(w, "De rol", %{depends_on: [legal]}, "ana")
      make_role_work(w, id, "role:site-manager")

      assert {:ok, _} = update(w, id, %{remove_depends_on: [legal]}, "ana")
      assert free(w, "ana", id) == []

      assert [%{to: "beto"} = notice] = free(w, "beto", id)
      assert works_pending(w, "beto") == [id]
      assert {:ok, _} = ack(w, "beto", notice)

      assert %{state: :in_progress, assignees: ["beto"]} = get!(w, id, "ana")
    end

    test "WK35 two that send the same notice at once send it once" do
      w = world()
      %{id: id, legal: legal, photos: photos} = publish(w)
      close!(w, legal)
      cut(w, photos)

      w = %{w | d: %{w.d | dependencies: LosesMark, idempotency: ReadBefore}}
      Process.put(:lose_mark, &(not &1.owes_free))
      # the first sends and stops before recording it
      assert {:ok, %{told: []}} = sweep(w)
      assert [_] = free(w, "ana", id)

      # the second read before the first had sent, and finds out under the lock
      assert {:ok, %{told: [^id]}} = sweep(w)
      assert [_] = free(w, "ana", id)
    end

    test "WK37 two hidden ones ended at once tell only once that something will not be done" do
      w = world()
      secrets = for n <- 1..2, do: work!(w, "Zanzibar #{n}", %{area: "secret"}, "marta")
      id = work!(w, "Publicar", %{assignees: ["ana"]})
      {:ok, _} = update(w, id, %{add_depends_on: secrets}, "marta")
      [first, second] = secrets

      w = %{w | d: %{w.d | dependencies: LosesMark}}
      cut(w, first, :rejected)
      Process.put(:lose_mark, & &1.stuck_told_at)
      # sent, and the process stops before recording that the dependency was told
      assert {:ok, %{told: []}} = sweep(w)
      assert [_] = stuck(w, "ana", id)

      cut(w, second, :rejected)
      assert {:ok, _} = sweep(w)
      assert {:ok, %{told: []}} = sweep(w)
      assert [_] = stuck(w, "ana", id)
      # who sees them is told of each
      assert Enum.any?(stuck(w, "marta", id), &(text(&1) =~ "Zanzibar 2"))
    end

    test "WK37 who another process just told of something hidden is not told of it again" do
      w = world()

      [first, second] =
        for n <- 1..2, do: work!(w, "Zanzibar #{n}", %{area: "secret"}, "marta")

      id = work!(w, "Publicar", %{assignees: ["ana"]})
      {:ok, _} = update(w, id, %{add_depends_on: [first, second]}, "marta")
      cut(w, second, :rejected)

      # between this process's reads and its lock: the first one ends too, and another process, which
      # saw it, tells ana and writes it down
      UnitOfWork.before_next_lock(w.env, fn ->
        cut(w, first, :rejected)
        told_elsewhere(w, id, first, "ana")
      end)

      assert {:ok, _} = sweep(w)
      assert stuck(w, "ana", id) == []
      # the others, whom nobody else told, do get it
      assert [_] = stuck(w, "pedro", id)
    end
  end

  describe "asked on the web before starting (WK43)" do
    @web %{}

    defp confirm(w, id, seen),
      do: update(w, id, %{state: :in_progress}, "ana", Map.put(@web, :confirm_waiting, seen))

    test "WK43 a screen that asks is refused with what it shows, and only that starts it" do
      w = world()
      %{id: id, legal: legal, photos: photos} = publish(w)

      assert {:error, %{code: :work_waiting, details: %{waits_for: seen}}} = confirm(w, id, nil)
      assert seen.hidden == false

      assert Enum.sort_by(seen.works, & &1.id) ==
               Enum.sort_by(
                 [
                   %{id: legal, title: "Textos legales", state: :open},
                   %{id: photos, title: "Fotos", state: :open}
                 ],
                 & &1.id
               )

      assert %{state: :open} = get!(w, id)
      # in whatever order
      assert {:ok, _} = confirm(w, id, %{seen | works: Enum.reverse(seen.works)})

      assert %{detail: %{anyway: true}} = Enum.find(get!(w, id).history, &(&1.kind == :state))
    end

    test "WK43 a dependency added between the reads and the lock is asked again" do
      w = world()
      %{id: id} = publish(w)
      {:error, %{details: %{waits_for: seen}}} = confirm(w, id, nil)
      plans = work!(w, "Planos")

      UnitOfWork.before_next_lock(w.env, fn ->
        {:ok, _} = update(w, id, %{add_depends_on: [plans]})
      end)

      assert {:error, %{code: :work_waiting, details: %{waits_for: now}}} = confirm(w, id, seen)
      assert plans in Enum.map(now.works, & &1.id)
      assert %{state: :open} = get!(w, id)
    end

    test "WK43 of what is hidden it says only that there is something, however many" do
      w = world()
      secrets = for n <- 1..2, do: work!(w, "Zanzibar #{n}", %{area: "secret"}, "marta")
      id = work!(w, "Publicar", %{assignees: ["ana"]})
      {:ok, _} = update(w, id, %{add_depends_on: secrets}, "marta")

      assert {:error, %{details: details}} = confirm(w, id, nil)
      assert details == %{waits_for: %{works: [], hidden: true}}
    end
  end

  describe "what another process told between the reads and the lock (WK37)" do
    test "WK37 one of the works of a notice told elsewhere is left out of it" do
      w = world()
      %{id: id, legal: legal, photos: photos} = publish(w)
      cut(w, legal, :rejected)
      cut(w, photos, :rejected)

      UnitOfWork.before_next_lock(w.env, fn -> told_elsewhere(w, id, legal, "ana") end)

      assert {:ok, _} = sweep(w)
      assert [notice] = stuck(w, "ana", id)
      assert text(notice) =~ "Fotos"
      refute text(notice) =~ "Textos legales"
    end
  end

  describe "acknowledging a work that waits (WK34)" do
    test "WK34 the answer says it did not start, also when the dependency came after the assignment" do
      w = world()
      secret = work!(w, "Zanzibar", %{area: "secret"}, "marta")
      id = work!(w, "Publicar", %{assignees: ["ana"]})
      [assignment] = inbox(w, "ana", id)
      {:ok, _} = update(w, id, %{add_depends_on: [secret]}, "marta")

      assert {:ok, %{waiting: true, hint: hint} = answer} = ack(w, "ana", assignment)
      assert Map.keys(answer) |> Enum.sort() == [:handoff_id, :hint, :status, :waiting]
      assert hint =~ "not started"
      refute hint =~ "Zanzibar"
      refute hint =~ secret
      assert %{state: :open, claim: nil} = get!(w, id)
    end

    test "WK34 an assignment this key cannot take stays in pending while the work waits" do
      w = world()
      legal = work!(w, "Textos")

      id =
        work!(w, "Publicar", %{
          assignees: ["ana"],
          agent: %{id: "k-a", name: "agent-a"},
          depends_on: [legal]
        })

      [assignment] = inbox(w, "ana", id)

      # given to another agent: this one keeps the handoff it got, and cannot take the work
      {:ok, _} =
        update(w, id, %{assign: ["ana"], agent: %{id: "k-b", name: "agent-b"}}, "pedro")

      assert Enum.any?(pending(w, "ana"), &(&1.id == assignment.handoff_id))
    end
  end

  describe "why a dependency changed (WK30)" do
    defp entries(w, id, actor),
      do:
        for(
          %{kind: kind} = e <- get!(w, id, actor).history,
          kind in [:dependency_added, :dependency_removed],
          do: {kind, e.detail.id, e.reason}
        )

    test "WK30 the reason of a change of dependencies is kept in its history" do
      w = world()
      legal = work!(w, "Textos")
      id = work!(w, "Publicar")

      assert {:ok, _} = update(w, id, %{add_depends_on: [legal], reason: "Faltan textos"})
      later(w, 1)
      assert {:ok, _} = update(w, id, %{remove_depends_on: [legal], reason: "Ya no"})

      assert entries(w, id, "pedro") == [
               {:dependency_added, legal, "Faltan textos"},
               {:dependency_removed, legal, "Ya no"}
             ]
    end

    test "WK38 the reason is read only by who sees every work of that change" do
      w = world()
      legal = work!(w, "Textos")
      secret = work!(w, "Zanzibar", %{area: "secret"}, "marta")
      id = work!(w, "Publicar")

      {:ok, _} =
        update(w, id, %{add_depends_on: [legal, secret], reason: "Por lo de Zanzibar"}, "marta")

      assert entries(w, id, "pedro") == [{:dependency_added, legal, nil}]
      refute inspect(get!(w, id, "pedro")) =~ "Zanzibar"

      assert entries(w, id, "marta") |> Enum.map(&elem(&1, 2)) ==
               List.duplicate("Por lo de Zanzibar", 2)
    end

    test "WK30 a reason the area does not keep, or that no column takes, is refused" do
      w = world()
      legal = work!(w, "Textos")
      id = work!(w, "Obra", %{area: "building-solutions"}, "ana")

      for reason <- ["avisa a eva@example.com", "a\0b"] do
        assert {:error, %{code: code}} =
                 update(w, id, %{add_depends_on: [legal], reason: reason}, "ana")

        assert code in [:forbidden_data, :invalid_input]
      end

      assert %{depends_on: []} = get!(w, id, "ana")
    end
  end

  describe "what cannot be seen (WK38)" do
    # marta makes pedro's visible work wait for a hidden one; `also` adds a second hidden one
    defp hidden(w, count \\ 1) do
      secrets = for n <- 1..count, do: work!(w, "Zanzibar #{n}", %{area: "secret"}, "marta")
      id = work!(w, "Publicar", %{assignees: ["ana"]})
      {:ok, _} = update(w, id, %{add_depends_on: secrets}, "marta")
      %{id: id, secrets: secrets}
    end

    defp tells_nothing!(answer, secrets) do
      said = inspect(answer, limit: :infinity, printable_limit: :infinity)

      for word <- ["Zanzibar", "secret" | secrets],
          do: refute(said =~ word, "#{word} in #{said}")

      answer
    end

    test "WK38 get, search and pending say only that it waits on something hidden" do
      for count <- [1, 2] do
        w = world()
        %{id: id, secrets: secrets} = hidden(w, count)

        for actor <- ~w(pedro ana) do
          view = tells_nothing!(get!(w, id, actor), secrets)
          assert %{waiting: true, waiting_on_hidden: true, depends_on: []} = view
          assert Enum.map(view.history, & &1.kind) == [:created, :assigned]

          [found] = tells_nothing!(search!(w, %{}, actor), secrets)
          assert %{waiting: true, waiting_on_hidden: true} = found
          refute Map.has_key?(found, :depends_on)

          tells_nothing!(pending(w, actor), secrets)
          assert works_pending(w, actor) == []
        end

        # who sees it reads it
        assert %{depends_on: [_ | _]} = get!(w, id, "marta")
        refute Map.has_key?(get!(w, id, "marta"), :waiting_on_hidden)
      end
    end

    test "WK38 the events of the waiting work say nothing of a hidden dependency" do
      w = world()
      cursor = w.d.events.head(w.d.scope)
      %{id: id, secrets: [secret]} = hidden(w)

      feed = fn actor ->
        {:ok, %{events: events}} =
          ListEvents.run(w.d, actor, %{kind: :work, target: %{area: "projects"}, cursor: cursor})

        for e <- events, e.work == id, do: e.type
      end

      assert "WorkDependenciesChanged" in feed.("marta")
      assert feed.("pedro") == ["WorkCreated", "WorkAssigned"]
      tells_nothing!(feed.("pedro"), [secret])
    end

    test "WK38 the refusal, the circle and both handoffs name nothing hidden and count nothing" do
      for count <- [1, 2] do
        w = world()
        %{id: id, secrets: secrets} = hidden(w, count)

        {:error, refusal} = update(w, id, %{state: :in_progress}, "ana", @agent)
        tells_nothing!(refusal, secrets)
        assert refusal.message =~ "a work you cannot see"
        assert length(String.split(refusal.message, "a work you cannot see")) == 2

        for secret <- secrets, do: close!(w, secret, :rejected, "marta")
        tells_nothing!(inbox(w, "ana", id), secrets)
        # one, however many ended
        assert [notice] = stuck(w, "ana", id)
        assert text(notice) =~ "algo que no puedes ver"
        assert [full | _] = stuck(w, "marta", id)
        assert text(full) =~ "Zanzibar"

        {:ok, _} = update(w, id, %{remove_depends_on: secrets}, "marta")
        assert [freed] = free(w, "ana", id)
        tells_nothing!(freed, secrets)
      end
    end

    test "WK38 one taken off by who cannot see it stays" do
      w = world()
      %{id: id, secrets: [secret]} = hidden(w)

      assert {:ok, %{changed: []}} = update(w, id, %{remove_depends_on: [secret]}, "pedro")
      assert %{depends_on: [%{id: ^secret}]} = get!(w, id, "marta")

      assert {:ok, _} =
               update(w, id, %{state: :in_progress, start_anyway: true}, "ana", @agent)
    end

    test "WK38 the limit counts what who declares sees, so it tells no number" do
      w = world()
      %{id: id} = hidden(w, 2)
      mine = for n <- 1..20, do: work!(w, "Mía #{n}")
      assert {:ok, _} = update(w, id, %{add_depends_on: mine})
    end

    test "WK38 a circle through hidden works says them once" do
      w = world()
      a = work!(w, "A")
      s1 = work!(w, "Zanzibar 1", %{area: "secret"}, "marta")
      s2 = work!(w, "Zanzibar 2", %{area: "secret"}, "marta")
      b = work!(w, "B")
      {:ok, _} = update(w, b, %{add_depends_on: [s1]}, "marta")
      {:ok, _} = update(w, s1, %{add_depends_on: [s2]}, "marta")
      {:ok, _} = update(w, s2, %{add_depends_on: [a]}, "marta")

      assert {:error, %{code: :dependency_circle} = error} = update(w, a, %{add_depends_on: [b]})
      tells_nothing!(error, [s1, s2])

      assert error.message =~
               ~s|"A" (#{a}) -> "B" (#{b}) -> a work you cannot see -> "A" (#{a})|
    end

    test "WK38 a hidden dependent leaves no trace, and one whose area stops being seen is left out" do
      w = world()
      legal = work!(w, "Textos")
      _secret = work!(w, "Zanzibar", %{area: "secret", depends_on: [legal]}, "marta")
      assert %{dependents: []} = tells_nothing!(get!(w, legal), [])
      assert length(get!(w, legal, "marta").dependents) == 1

      other = work!(w, "Norma", %{area: "regulations"}, "luis")
      id = work!(w, "Publicar")
      {:ok, _} = update(w, id, %{add_depends_on: [other]})
      assert %{depends_on: [%{title: "Norma"}]} = get!(w, id)

      hide(w, "regulations")
      view = get!(w, id)
      assert %{depends_on: [], waiting_on_hidden: true} = view
      refute inspect(view) =~ "Norma"
      refute inspect(view) =~ other
    end

    test "WK38 a dependency of a work that is gone holds nothing back and breaks nothing" do
      w = world()
      id = work!(w, "Publicar", %{assignees: ["ana"]})

      w.d.uow.in_area(w.d.scope, "projects", fn tx ->
        :ok =
          w.d.dependencies.save(tx, %Tejente.Knowledge.Work.Domain.Dependency{
            id: "dep_gone",
            work_id: id,
            depends_on: "work_gone",
            added_by: "gone",
            added_at: @at,
            owes_free: true
          })
      end)

      assert %{waiting: false, depends_on: []} = view = get!(w, id)
      refute inspect(view) =~ "work_gone"
      assert works_pending(w, "ana") == [id]
      assert {:ok, _} = sweep(w)
      assert {:ok, %{told: []}} = sweep(w)
    end
  end

  # the area is seen by the owner's role only from now on
  defp hide(w, area) do
    Env.update_net(w.d.scope, fn net ->
      update_in(net.areas[area].policy, &%{&1 | default_visibility: "role:technical-architect"})
    end)
  end
end
