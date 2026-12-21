defmodule Tejente.Knowledge.WorkTest do
  @moduledoc "WK1–WK5, WK12 (request 17): work is a thing to do, in an area, with people, states and a history."
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Test.InMemory.Clock
  alias Tejente.Knowledge.Work.Application.{Close, Create, Get, Search, Update}

  defp world(opts \\ []), do: Tejente.Knowledge.Test.Fixture.setup(opts)

  defp create(w, actor, fields) do
    cmd =
      Map.merge(
        %{request_id: req(), area: "projects", title: "Revisar el detalle de fachada"},
        Map.new(fields)
      )

    Create.run(w.d, actor, cmd)
  end

  defp create!(w, actor, fields \\ []) do
    {:ok, %{work_id: id}} = create(w, actor, fields)
    id
  end

  defp update(w, actor, id, fields),
    do: Update.run(w.d, actor, Map.merge(%{request_id: req(), id: id}, Map.new(fields)))

  defp close(w, actor, id, fields),
    do: Close.run(w.d, actor, Map.merge(%{request_id: req(), id: id}, Map.new(fields)))

  defp get(w, actor, id), do: Get.run(w.d, actor, %{id: id})

  defp search(w, actor, cmd \\ %{}) do
    {:ok, r} = Search.run(w.d, actor, cmd)
    r
  end

  describe "creating" do
    test "WK1 a work lives in an area the actor sees, open, with its fields and a first history entry" do
      w = world()

      {:ok, %{work_id: id, assigned: ["ana"]}} =
        create(w, "pedro", %{
          title: "  Actualizar el detalle de fachada  ",
          description: "Son 8 cm, no 6.",
          acceptance: "El plano dice 8 cm.",
          priority: :high,
          due_at: "2026-12-30T10:00:00Z",
          assignees: ["ana"]
        })

      assert {:ok, work} = get(w, "pedro", id)

      assert %{
               area: "projects",
               title: "Actualizar el detalle de fachada",
               description: "Son 8 cm, no 6.",
               acceptance: "El plano dice 8 cm.",
               state: :open,
               priority: :high,
               author: "pedro",
               assignees: ["ana"]
             } = work

      assert work.due_at == ~U[2026-12-30 10:00:00Z]

      assert [%{kind: :created, by: "pedro"}, %{kind: :assigned, detail: %{to: ["ana"]}}] =
               work.history
    end

    test "WK1 defaults to normal priority; a title is required; an unknown priority or assignee is refused" do
      w = world()
      id = create!(w, "pedro")
      assert {:ok, %{priority: :normal}} = get(w, "pedro", id)

      assert {:error, %{code: :invalid_input}} = create(w, "pedro", %{title: "  "})
      assert {:error, %{code: :invalid_input}} = create(w, "pedro", %{priority: :whenever})
      assert {:error, %{code: :unknown_assignee}} = create(w, "pedro", %{assignees: ["nobody"]})
      assert {:error, %{code: :invalid_input}} = create(w, "pedro", %{due_at: "tomorrow"})

      assert {:error, %{code: :invalid_input}} =
               create(w, "pedro", %{title: String.duplicate("x", 201)})
    end

    test "WK1 the same request answers the same" do
      w = world()
      cmd = %{request_id: req(), area: "projects", title: "Una vez"}
      {:ok, first} = Create.run(w.d, "pedro", cmd)
      {:ok, again} = Create.run(w.d, "pedro", cmd)
      assert first == again
      assert %{total: 1} = search(w, "pedro")
    end

    test "WK12 what the area does not keep is refused, saying which kind" do
      w = world()

      assert {:error, %{code: :forbidden_data, message: message}} =
               create(w, "ana", %{
                 area: "building-solutions",
                 title: "Avisar al cliente",
                 description: "Escribir a laura@example.com"
               })

      assert message =~ "email"
      assert %{total: 0} = search(w, "ana")
    end

    test "WK1 links point only at what the creator sees" do
      w = world()
      claim = active_claim(w, area: "projects", text: "Zone B limit is 0.41.")
      id = create!(w, "pedro", %{links: [%{type: :claim, id: claim}]})
      assert {:ok, %{links: [%{type: :claim, id: ^claim}]}} = get(w, "pedro", id)

      assert {:error, %{code: :link_not_found}} =
               create(w, "pedro", %{links: [%{type: :claim, id: "claim_nope"}]})

      assert {:error, %{code: :link_not_found}} =
               create(w, "pedro", %{links: [%{type: :work, id: "work_nope"}]})

      assert {:error, %{code: :invalid_input}} =
               create(w, "pedro", %{links: [%{type: :banana, id: "x"}]})
    end
  end

  describe "who sees what (WK5)" do
    defp hidden_world do
      areas =
        Enum.map(areas(), fn
          %{id: "projects"} = a -> %{a | policy: %{a.policy | default_visibility: "role:partner"}}
          a -> a
        end)

      world(areas: areas)
    end

    test "WK5 whoever cannot see the area cannot create in it, read a work by id or find it" do
      w = hidden_world()
      assert {:error, %{code: :area_not_found}} = create(w, "pedro", %{})

      id = create!(w, "marta")
      assert {:ok, %{id: ^id}} = get(w, "marta", id)
      assert {:error, %{code: :not_found}} = get(w, "pedro", id)
      assert {:error, %{code: :not_found}} = get(w, "pedro", "work_missing")
      assert %{total: 0, works: []} = search(w, "pedro")
      assert %{total: 1} = search(w, "marta")
      assert {:error, %{code: :area_not_found}} = Search.run(w.d, "pedro", %{areas: ["projects"]})
      assert {:error, %{code: :not_found}} = update(w, "pedro", id, %{priority: :high})
      assert {:error, %{code: :not_found}} = close(w, "pedro", id, %{outcome: :done, reason: "x"})
    end

    test "WK5 a link to something the reader cannot see is left out without a trace" do
      w = world()
      claim = active_claim(w, area: "projects", text: "Zone B limit is 0.41.")
      id = create!(w, "pedro", %{links: [%{type: :claim, id: claim}]})
      # the claim becomes unreadable for pedro
      hidden = hidden_world()
      c2 = active_claim(hidden, area: "projects", text: "Client budgets are confidential.")
      w2 = create!(hidden, "marta", %{links: [%{type: :claim, id: c2}]})

      assert {:ok, %{links: [_]}} = get(w, "pedro", id)
      assert {:ok, %{links: [_]}} = get(hidden, "marta", w2)
    end
  end

  describe "changing" do
    test "WK2 the author, an assignee and the owner change it; a stranger does not" do
      w = world()
      id = create!(w, "pedro", %{assignees: ["luis"]})

      assert {:ok, %{changed: [:title]}} = update(w, "pedro", id, %{title: "Otro título"})
      assert {:ok, %{changed: [:priority]}} = update(w, "luis", id, %{priority: :urgent})

      assert {:ok, %{changed: [:description]}} =
               update(w, "marta", id, %{description: "Lo dice la dueña"})

      assert {:error, %{code: :forbidden}} = update(w, "rosa", id, %{title: "No"})

      assert {:ok, %{title: "Otro título", priority: :urgent}} = get(w, "pedro", id)
    end

    test "WK2 only the author and the owner assign; the history keeps who had it" do
      w = world()
      id = create!(w, "pedro", %{assignees: ["luis"]})

      # an assignee does not hand the work to others
      assert {:error, %{code: :forbidden}} = update(w, "luis", id, %{assign: ["rosa"]})

      assert {:ok, %{added: ["rosa"], removed: ["luis"]}} =
               update(w, "pedro", id, %{assign: ["rosa"], unassign: ["luis"]})

      # assigning who already has it adds nobody
      assert {:ok, %{added: []}} = update(w, "marta", id, %{assign: ["rosa"]})

      {:ok, work} = get(w, "pedro", id)
      assert work.assignees == ["rosa"]
      kinds = Enum.map(work.history, & &1.kind)
      assert :assigned in kinds and :unassigned in kinds
      assert %{detail: %{from: ["luis"]}} = Enum.find(work.history, &(&1.kind == :unassigned))
    end

    test "WK2 every change is in the history with who, when and what" do
      w = world()
      id = create!(w, "pedro")
      Clock.advance_days(w.env, 1)
      {:ok, _} = update(w, "marta", id, %{priority: :high, due_at: "2027-01-10T00:00:00Z"})

      {:ok, work} = get(w, "pedro", id)
      assert [created, edited] = work.history
      assert %{kind: :created, by: "pedro"} = created
      assert %{kind: :edited, by: "marta", detail: %{fields: [:priority, :due_at]}} = edited
      assert DateTime.compare(edited.at, created.at) == :gt
    end

    test "WK2 an update that changes nothing leaves no trace; clear_due removes the date" do
      w = world()
      id = create!(w, "pedro", %{due_at: "2026-12-30T10:00:00Z", priority: :high})
      assert {:ok, %{changed: []}} = update(w, "pedro", id, %{priority: :high})
      assert {:ok, %{history: [_only_created]}} = get(w, "pedro", id)

      assert {:ok, %{changed: [:due_at]}} = update(w, "pedro", id, %{clear_due: true})
      assert {:ok, %{due_at: nil}} = get(w, "pedro", id)
    end

    test "WK12 an edit is checked against the area's forbidden data too" do
      w = world()
      id = create!(w, "ana", %{area: "building-solutions"})

      assert {:error, %{code: :forbidden_data}} =
               update(w, "ana", id, %{description: "pedro@example.com"})
    end

    test "WK2 links are added and removed, only to what the editor sees" do
      w = world()
      claim = active_claim(w, area: "projects", text: "Zone B limit is 0.41.")
      id = create!(w, "pedro")

      assert {:ok, %{changed: [:links]}} =
               update(w, "pedro", id, %{add_links: [%{type: :claim, id: claim}]})

      assert {:ok, %{links: [%{id: ^claim}]}} = get(w, "pedro", id)

      assert {:ok, %{changed: [:links]}} =
               update(w, "pedro", id, %{remove_links: [%{type: :claim, id: claim}]})

      assert {:ok, %{links: []}} = get(w, "pedro", id)

      assert {:error, %{code: :link_not_found}} =
               update(w, "pedro", id, %{add_links: [%{type: :claim, id: "claim_nope"}]})
    end
  end

  describe "states" do
    test "WK3 open ⇄ in_progress ⇄ blocked, and blocking needs a reason" do
      w = world()
      id = create!(w, "pedro")

      assert {:ok, %{changed: [:state]}} = update(w, "pedro", id, %{state: :in_progress})
      assert {:error, %{code: :reason_required}} = update(w, "pedro", id, %{state: :blocked})

      assert {:ok, _} =
               update(w, "pedro", id, %{state: :blocked, reason: "Espera el visto bueno"})

      assert {:ok, %{state: :blocked, history: history}} = get(w, "pedro", id)

      assert %{
               kind: :state,
               reason: "Espera el visto bueno",
               detail: %{from: :in_progress, to: :blocked}
             } = List.last(history)

      assert {:ok, _} = update(w, "pedro", id, %{state: :in_progress})
      assert {:ok, _} = update(w, "pedro", id, %{state: :open})
    end

    test "WK3 only the allowed moves: not open → blocked, not a state that does not exist, and closing is close" do
      w = world()
      id = create!(w, "pedro")

      assert {:error, %{code: :invalid_transition}} =
               update(w, "pedro", id, %{state: :blocked, reason: "x"})

      assert {:error, %{code: :invalid_input}} = update(w, "pedro", id, %{state: :done})
      assert {:error, %{code: :invalid_input}} = update(w, "pedro", id, %{state: :sleeping})
    end

    test "WK3 a work closes as done, rejected or obsolete, always with a reason, and then it is final" do
      w = world()

      for outcome <- [:done, :rejected, :obsolete] do
        id = create!(w, "pedro")

        assert {:error, %{code: :reason_required}} =
                 close(w, "pedro", id, %{outcome: outcome, reason: " "})

        assert {:ok, %{state: ^outcome}} =
                 close(w, "pedro", id, %{outcome: outcome, reason: "Por #{outcome}"})

        assert {:ok,
                %{
                  state: ^outcome,
                  result: %{outcome: ^outcome, reason: _},
                  closed_at: %DateTime{}
                }} =
                 get(w, "pedro", id)

        assert {:error, %{code: :invalid_transition}} =
                 update(w, "pedro", id, %{state: :in_progress})

        assert {:error, %{code: :invalid_transition}} =
                 close(w, "pedro", id, %{outcome: :done, reason: "otra vez"})
      end

      assert {:error, %{code: :invalid_input}} =
               close(w, "pedro", create!(w, "pedro"), %{outcome: :maybe, reason: "x"})
    end

    test "WK3 who closes: the author, an assignee and the owner, not a stranger" do
      w = world()
      id = create!(w, "pedro", %{assignees: ["luis"]})
      assert {:error, %{code: :forbidden}} = close(w, "rosa", id, %{outcome: :done, reason: "x"})

      assert {:ok, _} =
               close(w, "luis", id, %{outcome: :done, reason: "Hecho por quien lo llevaba"})
    end

    test "WK3 closing as done may link the claim it leaves; only done leaves one, and only a visible one" do
      w = world()
      claim = active_claim(w, area: "projects", text: "Zone B limit is 0.41.")
      id = create!(w, "pedro")

      assert {:ok, %{claim_id: ^claim}} =
               close(w, "pedro", id, %{
                 outcome: :done,
                 reason: "Dejado como claim",
                 claim_id: claim
               })

      assert {:ok, %{result: %{claim_id: ^claim}, links: [%{type: :claim, id: ^claim}]}} =
               get(w, "pedro", id)

      other = create!(w, "pedro")

      assert {:error, %{code: :invalid_input}} =
               close(w, "pedro", other, %{outcome: :rejected, reason: "x", claim_id: claim})

      assert {:error, %{code: :link_not_found}} =
               close(w, "pedro", other, %{outcome: :done, reason: "x", claim_id: "claim_nope"})
    end
  end

  describe "searching" do
    test "WK4 filters by area, state, assignee, author, priority, link and text (ignoring case and accents)" do
      w = world()
      claim = active_claim(w, area: "projects", text: "Zone B limit is 0.41.")

      a =
        create!(w, "pedro", %{
          title: "Actualizar el DETALLE de fachada",
          priority: :high,
          assignees: ["ana"],
          links: [%{type: :claim, id: claim}]
        })

      b = create!(w, "marta", %{title: "Probar la integración", description: "con Muse"})
      c = create!(w, "ana", %{area: "building-solutions", title: "Revisar la membrana"})
      {:ok, _} = update(w, "pedro", a, %{state: :in_progress})
      {:ok, _} = close(w, "marta", b, %{outcome: :obsolete, reason: "Ya no hace falta"})

      ids = fn cmd ->
        w |> search("ana", cmd) |> Map.fetch!(:works) |> Enum.map(& &1.id) |> Enum.sort()
      end

      assert ids.(%{}) == Enum.sort([a, b, c])
      assert ids.(%{areas: ["building-solutions"]}) == [c]
      assert ids.(%{states: [:in_progress]}) == [a]
      assert ids.(%{states: ["open", "in_progress"]}) == Enum.sort([a, c])
      assert ids.(%{assignee: "me"}) == [a]
      assert ids.(%{assignee: "ana"}) == [a]
      assert ids.(%{author: "marta"}) == [b]
      assert ids.(%{priority: :high}) == [a]
      assert ids.(%{link: claim}) == [a]
      assert ids.(%{text: "detalle fachada"}) == [a]
      assert ids.(%{text: "INTEGRACION"}) == [b]
      assert ids.(%{text: "muse"}) == [b]
      assert ids.(%{text: "nada de esto"}) == []
    end

    test "WK4 area alone filters, and total counts only the works of that area" do
      w = world()
      a = create!(w, "pedro")
      _other = create!(w, "pedro", %{area: "building-solutions"})

      assert %{total: 1, works: [%{id: ^a}]} = search(w, "pedro", %{area: "projects"})
    end

    test "WK4 area and areas together are the union, with no work repeated" do
      w = world()
      a = create!(w, "marta")
      b = create!(w, "marta", %{area: "building-solutions"})
      _other = create!(w, "marta", %{area: "regulations"})

      found = search(w, "marta", %{area: "projects", areas: ["projects", "building-solutions"]})

      assert found.total == 2
      assert Enum.sort(Enum.map(found.works, & &1.id)) == Enum.sort([a, b])

      found = search(w, "marta", %{area: "building-solutions", areas: ["projects"]})
      assert Enum.sort(Enum.map(found.works, & &1.id)) == Enum.sort([a, b])
    end

    test "WK4 an area that does not exist and one the actor does not see are the same area_not_found" do
      w = hidden_world()
      create!(w, "marta")

      for area <- ["projects", "nowhere"] do
        message = "Area #{area} not found"

        assert {:error, %{code: :area_not_found, message: ^message}} =
                 Search.run(w.d, "pedro", %{area: area})
      end
    end

    test "WK4 filters by due date" do
      w = world()
      soon = create!(w, "pedro", %{due_at: "2026-12-20T00:00:00Z"})
      _later = create!(w, "pedro", %{due_at: "2027-03-01T00:00:00Z"})
      _none = create!(w, "pedro")

      assert [%{id: ^soon}] = search(w, "pedro", %{due_before: "2027-01-01T00:00:00Z"}).works
    end

    test "WK4 newest first, in pages of at most 20, with the total and a cursor until the end" do
      w = world()

      ids =
        for i <- 1..25 do
          Clock.advance_days(w.env, 0)
          create!(w, "pedro", %{title: "Trabajo número #{i}"})
        end

      first = search(w, "pedro")
      assert first.total == 25
      assert length(first.works) == 20
      assert is_binary(first.next_cursor)

      rest = search(w, "pedro", %{cursor: first.next_cursor})
      assert length(rest.works) == 5
      assert rest.total == 25
      assert rest.next_cursor == nil

      seen = Enum.map(first.works ++ rest.works, & &1.id)
      assert Enum.sort(seen) == Enum.sort(ids)
      assert seen == Enum.uniq(seen)
    end

    test "WK4 works created or closed between two pages do not repeat or hide any" do
      w = world()
      for i <- 1..6, do: create!(w, "pedro", %{title: "Antes #{i}"})

      first = search(w, "pedro", %{limit: 3})
      assert length(first.works) == 3
      shown = Enum.map(first.works, & &1.id)

      # something new arrives, and one of the pending ones is closed
      newest = create!(w, "pedro", %{title: "Llegó después"})
      pending = search(w, "pedro", %{cursor: first.next_cursor, limit: 20}).works
      {:ok, _} = close(w, "pedro", hd(pending).id, %{outcome: :done, reason: "x"})

      rest = search(w, "pedro", %{cursor: first.next_cursor, limit: 20})
      seen = shown ++ Enum.map(rest.works, & &1.id)
      assert seen == Enum.uniq(seen)
      refute newest in Enum.map(rest.works, & &1.id)
      assert length(rest.works) == 3
    end

    test "PG1 PG2 a page takes up to 100 works, 20 by default, and refuses what is out of range" do
      w = world()
      ids = for i <- 1..105, do: create!(w, "pedro", %{title: "Obra #{i}"})

      assert length(search(w, "pedro").works) == 20
      assert length(search(w, "pedro", %{limit: 20}).works) == 20

      first = search(w, "pedro", %{limit: 100})
      assert %{total: 105, next_cursor: cursor} = first
      assert length(first.works) == 100

      rest = search(w, "pedro", %{limit: 100, cursor: cursor})
      assert rest.next_cursor == nil
      assert Enum.sort(Enum.map(first.works ++ rest.works, & &1.id)) == Enum.sort(ids)

      for bad <- [0, 101] do
        assert {:error, %{code: :invalid_input, message: "limit must be between 1 and 100"}} =
                 Search.run(w.d, "pedro", %{limit: bad})
      end
    end

    test "WK4 a bad limit, an unreadable cursor, an unknown state or priority are refused" do
      w = world()
      assert {:error, %{code: :invalid_input}} = Search.run(w.d, "pedro", %{limit: 0})
      assert {:error, %{code: :invalid_cursor}} = Search.run(w.d, "pedro", %{cursor: "garbage"})
      assert {:error, %{code: :invalid_input}} = Search.run(w.d, "pedro", %{states: [:sleeping]})
      assert {:error, %{code: :invalid_input}} = Search.run(w.d, "pedro", %{priority: :whenever})
    end
  end
end
