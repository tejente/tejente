defmodule Tejente.Knowledge.WorkNotesTest do
  @moduledoc "WK24–WK26, WK28 (SPRINT-138): notes on a work, without rewriting its description."
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Test.InMemory.{Env, UnitOfWork}

  alias Tejente.Knowledge.Work.Application.{
    AddNote,
    Close,
    Create,
    Get,
    RemoveNote,
    Search,
    Update
  }

  @claude %{key: "claude", key_id: "k-claude", available: ["k-claude", "k-muse"]}
  @muse %{key: "muse", key_id: "k-muse", available: ["k-claude", "k-muse"]}
  @at ~U[2026-12-10 10:00:00.000Z]

  defp world(opts \\ []), do: Tejente.Knowledge.Test.Fixture.setup(Keyword.put(opts, :now, @at))

  defp later(w, minutes), do: Env.update(w.env, &%{&1 | clock: DateTime.add(@at, minutes * 60)})

  # pedro wrote it, ana carries it, marta owns the area, eva only sees it
  defp work(w, fields \\ %{}) do
    cmd =
      Map.merge(
        %{
          request_id: req(),
          area: "projects",
          title: "Tarea",
          description: "Lo pedido.",
          acceptance: "Hecho así.",
          assignees: ["ana"]
        },
        fields
      )

    {:ok, %{work_id: id}} = Create.run(w.d, "pedro", cmd)
    id
  end

  defp note(w, actor, id, text, opts \\ %{}, request \\ nil),
    do: AddNote.run(w.d, actor, %{request_id: request || req(), id: id, note: text}, opts)

  defp note!(w, actor, id, text, opts \\ %{}) do
    {:ok, %{note_id: note_id}} = note(w, actor, id, text, opts)
    note_id
  end

  defp remove(w, actor, id, note_id, request \\ nil),
    do: RemoveNote.run(w.d, actor, %{request_id: request || req(), id: id, note_id: note_id})

  defp get(w, actor, id, fields \\ %{}), do: Get.run(w.d, actor, Map.put(fields, :id, id))

  defp notes(w, id) do
    {:ok, %{notes: notes}} = get(w, "pedro", id)
    notes
  end

  defp texts(w, id), do: Enum.map(notes(w, id), & &1[:text])

  defp close(w, id),
    do: Close.run(w.d, "ana", %{request_id: req(), id: id, outcome: :done, reason: "Hecho"})

  defp update(w, actor, id, fields, opts \\ %{}),
    do: Update.run(w.d, actor, Map.merge(%{request_id: req(), id: id}, fields), opts)

  defp stored(w, id), do: w.d.work.get(w.d.scope, id)

  defp suspend(w), do: :ok = w.d.network_status.record(w.d.scope, :suspended)

  describe "writing a note (WK24)" do
    test "WK24 the note keeps author, agent and date, and leaves description, criterion, state and dates as they were" do
      w = world()
      id = work(w)
      before = stored(w, id)
      later(w, 5)

      assert {:ok, %{work_id: ^id, note_id: by_agent}} =
               note(w, "ana", id, "  Voy por la mitad.  ", @claude)

      later(w, 6)
      by_person = note!(w, "pedro", id, "Gracias.")

      assert [person, agent] = notes(w, id)
      assert %{id: ^by_person, author: "pedro", text: "Gracias."} = person
      refute Map.has_key?(person, :agent)
      assert %{id: ^by_agent, author: "ana", agent: "claude", text: "Voy por la mitad."} = agent
      assert agent.at == DateTime.add(@at, 300)
      assert stored(w, id) == before
    end

    test "WK24 two notes written at once are both kept and the work does not change" do
      w = world()
      id = work(w)
      before = stored(w, id)

      # the second arrives after the first has read and before it takes the lock
      UnitOfWork.before_next_lock(w.env, fn -> note!(w, "pedro", id, "Segunda") end)
      note!(w, "ana", id, "Primera")

      assert texts(w, id) == ["Primera", "Segunda"]
      assert stored(w, id) == before
    end

    test "WK24 the author, an assignee and the owner of the area write; who only sees the area is refused" do
      w = world()
      id = work(w)

      for actor <- ~w(pedro ana marta), do: assert({:ok, _} = note(w, actor, id, "De #{actor}"))
      assert {:error, %{code: :forbidden}} = note(w, "eva", id, "De eva")
      assert length(notes(w, id)) == 3
    end

    test "WK24 who cannot see the area gets the not_found of a missing work, whatever the note says" do
      areas =
        Enum.map(areas(), fn
          %{id: "projects"} = a -> %{a | policy: %{a.policy | default_visibility: "role:partner"}}
          a -> a
        end)

      w = world(areas: areas)

      {:ok, %{work_id: id}} =
        Create.run(w.d, "marta", %{request_id: req(), area: "projects", title: "Oculta"})

      {:ok, %{note_id: note_id}} = note(w, "marta", id, "Secreta")

      for text <- ["Hola", "", String.duplicate("x", 3000)] do
        assert {:error, %{code: :not_found, message: hidden}} = note(w, "pedro", id, text)
        assert {:error, %{code: :not_found, message: missing}} = note(w, "pedro", "work_no", text)
        assert hidden == "Work #{id} not found"
        assert missing == "Work work_no not found"
      end

      assert {:error, %{code: :not_found}} = remove(w, "pedro", id, note_id)
      assert {:error, %{code: :not_found}} = get(w, "pedro", id, %{limit: 0})
    end

    test "WK24 a note while another key holds the work is kept and the holder stays; the holder's note renews the lease" do
      w = world()
      id = work(w)
      {:ok, _} = update(w, "ana", id, %{state: :in_progress}, @claude)
      held = stored(w, id).claim

      later(w, 10)
      note!(w, "ana", id, "Otro agente", @muse)
      note!(w, "pedro", id, "Una persona")
      assert stored(w, id).claim == held

      later(w, 20)
      note!(w, "ana", id, "Quien lo tiene", @claude)
      assert stored(w, id).claim == %{held | expires_at: DateTime.add(@at, 80 * 60)}
      assert stored(w, id).updated_at == @at
    end

    test "WK24 a note of the holder after the lease does not take the work again" do
      w = world()
      id = work(w)
      {:ok, _} = update(w, "ana", id, %{state: :in_progress}, @claude)
      held = stored(w, id).claim

      later(w, 61)
      note!(w, "ana", id, "Tarde", @claude)
      assert stored(w, id).claim == held
      assert {:ok, %{claim: nil}} = get(w, "ana", id)
    end

    test "WK24 a note that arrives while the work is being closed is before the closing or refused" do
      w = world()
      id = work(w)

      UnitOfWork.before_next_lock(w.env, fn -> {:ok, _} = close(w, id) end)

      assert {:error, %{code: :invalid_transition, message: message}} =
               note(w, "pedro", id, "Llega tarde")

      assert message =~ "takes no more notes"
      assert notes(w, id) == []
    end

    test "WK24 a closed work takes no note and says why" do
      w = world()
      id = work(w)
      {:ok, _} = close(w, id)

      assert {:error, %{code: :invalid_transition, message: message}} = note(w, "ana", id, "No")
      assert message =~ "is done"
      assert message =~ "takes no more notes"
    end

    test "WK24 who stops managing the work between the read and the lock is refused" do
      w = world()
      id = work(w)

      UnitOfWork.before_next_lock(w.env, fn ->
        {:ok, _} = update(w, "pedro", id, %{unassign: ["ana"]})
      end)

      assert {:error, %{code: :forbidden}} = note(w, "ana", id, "Ya no")
      assert notes(w, id) == []
    end

    test "WK24 the same requestId adds no second note, and is not answered to who may no longer write" do
      w = world()
      id = work(w)

      assert {:ok, first} = note(w, "ana", id, "Una", %{}, "r1")
      assert {:ok, ^first} = note(w, "ana", id, "Una", %{}, "r1")
      assert texts(w, id) == ["Una"]

      {:ok, _} = update(w, "pedro", id, %{unassign: ["ana"]})
      assert {:error, %{code: :forbidden}} = note(w, "ana", id, "Una", %{}, "r1")
    end

    test "WK24 a repeat that crosses the first one adds no second note" do
      w = world()
      id = work(w)

      UnitOfWork.before_next_lock(w.env, fn -> {:ok, _} = note(w, "ana", id, "Una", %{}, "r1") end)

      assert {:ok, %{note_id: note_id}} = note(w, "ana", id, "Una", %{}, "r1")
      assert [%{id: ^note_id}] = notes(w, id)
    end

    test "WK24 empty, too long, with forbidden data or past 200 is refused, each with its own message" do
      w = world()
      id = work(w)

      assert {:error, %{code: :invalid_input, message: "note is required"}} =
               note(w, "ana", id, " \n ")

      assert {:error, %{code: :invalid_input, message: "note has at most 2000 characters"}} =
               note(w, "ana", id, String.duplicate("x", 2001))

      assert {:ok, _} = note(w, "ana", id, String.duplicate("x", 2000))

      {:ok, %{work_id: kept}} =
        Create.run(w.d, "ana", %{request_id: req(), area: "building-solutions", title: "Obra"})

      assert {:error, %{code: :forbidden_data, message: message}} =
               note(w, "ana", kept, "Escribir a laura@example.com")

      assert message =~ "(email)"
      assert message =~ "take it out of the note"

      for n <- 2..200, do: note!(w, "ana", id, "n#{n}")
      last = hd(notes(w, id)).id
      {:ok, _} = remove(w, "ana", id, last)

      assert {:error, %{code: :invalid_input, message: full}} = note(w, "ana", id, "Una más")
      assert full =~ "at most 200 notes, removed ones included"
    end

    test "WK24 a suspended network takes and removes no note" do
      w = world()
      id = work(w)
      note_id = note!(w, "ana", id, "Antes")
      suspend(w)

      assert {:error, %{code: :network_suspended}} = note(w, "ana", id, "No")
      assert {:error, %{code: :network_suspended}} = remove(w, "ana", id, note_id)
      assert texts(w, id) == ["Antes"]
    end

    test "WK24 the event of a note carries its id and no text, and reaches no feed of the work" do
      w = world()
      id = work(w)
      note_id = note!(w, "ana", id, "Texto reservado")
      {:ok, _} = remove(w, "ana", id, note_id)

      events = w.d.events.read(w.d.scope, %{}) |> Enum.to_list()

      assert [added, removed] =
               Enum.filter(events, &(&1.type in ["WorkNoteAdded", "WorkNoteRemoved"]))

      assert %{stream: "work:" <> ^id, area: "projects", data: %{note_id: ^note_id}} = added
      assert removed.data.note_id == note_id
      refute inspect(events) =~ "Texto reservado"

      for type <- ["WorkNoteAdded", "WorkNoteRemoved"],
          do: assert(Tejente.Knowledge.Shared.Application.Routing.category(type) == nil)
    end
  end

  describe "reading the notes (WK25)" do
    test "WK25 get gives them newest first, 10 by default, with the total and a cursor; search gives none" do
      w = world()
      id = work(w)
      for n <- 1..12, do: note!(w, "ana", id, "n#{n}")

      assert {:ok, %{notes: first, notes_total: 12, next_cursor: cursor} = got} =
               get(w, "eva", id)

      assert Enum.map(first, & &1.text) == Enum.map(12..3//-1, &"n#{&1}")
      assert got.description == "Lo pedido."

      note!(w, "ana", id, "n13")

      assert {:ok, %{notes: rest, notes_total: 13} = last} =
               get(w, "eva", id, %{cursor: cursor})

      assert Enum.map(rest, & &1.text) == ["n2", "n1"]
      refute Map.has_key?(last, :next_cursor)

      assert {:ok, %{notes: all}} = get(w, "eva", id, %{limit: 100})
      assert length(all) == 13

      {:ok, %{works: [found]}} = Search.run(w.d, "eva", %{})
      refute Map.has_key?(found, :notes)
    end

    test "WK25 a work with no notes says so" do
      w = world()
      id = work(w)
      assert {:ok, %{notes: [], notes_total: 0} = got} = get(w, "ana", id)
      refute Map.has_key?(got, :next_cursor)
    end

    test "WK25 a limit out of range and the cursor of another work are refused" do
      w = world()
      one = work(w)
      two = work(w)
      for id <- [one, two], n <- 1..2, do: note!(w, "ana", id, "n#{n}")
      {:ok, %{next_cursor: cursor}} = get(w, "ana", one, %{limit: 1})

      assert {:error, %{code: :invalid_cursor}} = get(w, "ana", two, %{cursor: cursor})
      assert {:error, %{code: :invalid_cursor}} = get(w, "ana", two, %{cursor: "nope"})

      for n <- [-1, 0, 201, 10_000_000_000, "1"] do
        forged = Tejente.Knowledge.Shared.Application.Page.encode(:work_notes, {two, n})
        assert {:error, %{code: :invalid_cursor}} = get(w, "ana", two, %{cursor: forged})
      end

      assert {:error, %{code: :invalid_input}} = get(w, "ana", one, %{limit: 101})
    end
  end

  describe "removing a note (WK26)" do
    test "WK26 its author or the owner of the area removes it, also in a closed work; the place stays" do
      w = world()
      id = work(w)
      mine = note!(w, "ana", id, "Mía", @claude)
      other = note!(w, "ana", id, "Otra")
      {:ok, _} = close(w, id)
      later(w, 7)

      assert {:ok, %{work_id: ^id, note_id: ^mine}} = remove(w, "ana", id, mine)
      assert {:ok, _} = remove(w, "marta", id, other)

      assert [by_owner, by_author] = notes(w, id)

      assert by_author == %{
               id: mine,
               author: "ana",
               agent: "claude",
               at: @at,
               removed_by: "ana",
               removed_at: DateTime.add(@at, 7 * 60)
             }

      assert %{removed_by: "marta", author: "ana"} = by_owner
      refute Map.has_key?(by_owner, :text)
    end

    test "WK26 repeating the removal changes nothing, whoever of the two repeats it" do
      w = world()
      id = work(w)
      note_id = note!(w, "ana", id, "Una")
      {:ok, first} = remove(w, "ana", id, note_id, "r1")
      [gone] = notes(w, id)
      later(w, 9)

      assert {:ok, ^first} = remove(w, "ana", id, note_id, "r1")
      assert {:ok, ^first} = remove(w, "marta", id, note_id)
      assert notes(w, id) == [gone]

      events = w.d.events.read(w.d.scope, %{}) |> Enum.to_list()
      assert Enum.count(events, &(&1.type == "WorkNoteRemoved")) == 1
    end

    test "WK26 an assignee or the author of the work who did not write it is refused, also once it is removed" do
      w = world()
      id = work(w)
      note_id = note!(w, "marta", id, "De marta")

      assert {:error, %{code: :forbidden}} = remove(w, "ana", id, note_id)
      assert {:error, %{code: :forbidden}} = remove(w, "pedro", id, note_id)
      assert texts(w, id) == ["De marta"]

      {:ok, _} = remove(w, "marta", id, note_id)
      assert {:error, %{code: :forbidden}} = remove(w, "ana", id, note_id)
    end

    test "WK26 a note of another work, or none, is not found" do
      w = world()
      one = work(w)
      two = work(w)
      note_id = note!(w, "ana", one, "Una")

      for wrong <- [note_id, "note_no", nil] do
        assert {:error, %{code: :not_found, message: message}} = remove(w, "ana", two, wrong)
        assert message == "Note #{wrong} not found"
      end
    end
  end

  describe "a retiring area (WK24, WK26)" do
    defp retire(w),
      do: Env.update_net(w.d.scope, fn net -> put_in(net.areas["projects"].status, :retiring) end)

    test "WK24 WK26 takes and removes no note" do
      w = world()
      id = work(w)
      note_id = note!(w, "ana", id, "Antes")
      retire(w)

      assert {:error, %{code: :area_retiring}} = note(w, "ana", id, "No")
      assert {:error, %{code: :area_retiring}} = remove(w, "ana", id, note_id)
      assert texts(w, id) == ["Antes"]
    end

    test "WK24 WK26 also when the area starts retiring between the read and the lock" do
      for write <- [:note, :remove] do
        w = world()
        id = work(w)
        note_id = note!(w, "ana", id, "Antes")
        UnitOfWork.before_next_lock(w.env, fn -> retire(w) end)

        result =
          if write == :note,
            do: note(w, "ana", id, "No"),
            else: remove(w, "ana", id, note_id)

        assert {:error, %{code: :area_retiring}} = result
        assert texts(w, id) == ["Antes"]
      end
    end
  end

  describe "a reason with nothing to change (WK28)" do
    test "WK28 is refused, pointing to work note, and nothing changes" do
      w = world()
      id = work(w)
      before = stored(w, id)

      for fields <- [%{reason: "Voy bien"}, %{reason: "Voy bien", assign: [], clear_due: false}] do
        assert {:error, %{code: :invalid_input, message: message}} =
                 update(w, "ana", id, fields)

        assert message =~ "work note"
      end

      assert stored(w, id) == before
    end

    test "WK28 with a change of state it works as before, and an update with no reason still renews" do
      w = world()
      id = work(w)
      {:ok, _} = update(w, "ana", id, %{state: :in_progress}, @claude)

      later(w, 10)
      assert {:ok, %{changed: []}} = update(w, "ana", id, %{reason: "  "}, @claude)
      assert stored(w, id).claim.expires_at == DateTime.add(@at, 70 * 60)

      assert {:ok, %{changed: [:state]}} =
               update(w, "ana", id, %{state: :blocked, reason: "Falta el dato"}, @claude)

      assert List.last(stored(w, id).history).reason == "Falta el dato"
    end

    defp refused_writing_nothing(w, actor, id, fields, opts) do
      before = stored(w, id)
      events = w.d.events.head(w.d.scope)

      assert {:error, %{code: :invalid_input, message: message}} =
               update(w, actor, id, fields, opts)

      assert message =~ "work note"
      assert stored(w, id) == before
      assert w.d.events.head(w.d.scope) == events
    end

    test "WK28 a state, a title, an assignee that change nothing lose no reason: refused, nothing written" do
      w = world()
      id = work(w)
      {:ok, _} = update(w, "ana", id, %{state: :in_progress}, @claude)
      later(w, 10)

      # the holder asking again for what it has: the lease is not renewed either
      refused_writing_nothing(w, "ana", id, %{state: :in_progress, reason: "Voy"}, @claude)
      refused_writing_nothing(w, "ana", id, %{title: "Tarea", reason: "Voy"}, @claude)
      refused_writing_nothing(w, "pedro", id, %{assign: ["ana"], reason: "Tuyo"}, %{})
      refused_writing_nothing(w, "pedro", id, %{unassign: ["eva"], reason: "No"}, %{})

      {:ok, _} = update(w, "ana", id, %{state: :blocked, reason: "Falta"}, @claude)
      refused_writing_nothing(w, "ana", id, %{state: :blocked, reason: "Sigue"}, @claude)
    end

    test "WK28 taking a free or expired work with in_progress and a reason works as before" do
      w = world()
      id = work(w)
      {:ok, _} = update(w, "ana", id, %{state: :in_progress})

      assert {:ok, %{changed: [:claim]}} =
               update(w, "ana", id, %{state: :in_progress, reason: "Mío"}, @claude)

      later(w, 61)

      assert {:ok, %{changed: [:claim]}} =
               update(w, "ana", id, %{state: :in_progress, reason: "Otra vez"}, @claude)

      later(w, 130)

      assert {:ok, %{changed: [:claim]}} =
               update(w, "ana", id, %{state: :in_progress, reason: "Yo"}, @muse)
    end

    test "WK28 a repeated requestId answers as it did, also when the repeat crosses the first" do
      w = world()
      id = work(w)
      {:ok, _} = update(w, "ana", id, %{state: :in_progress}, @claude)

      cmd = %{request_id: "block-1", id: id, state: :blocked, reason: "Falta"}
      again = fn -> Update.run(w.d, "ana", cmd, @claude) end
      UnitOfWork.before_next_lock(w.env, fn -> {:ok, _} = again.() end)

      assert {:ok, %{changed: [:state]} = first} = again.()
      assert {:ok, ^first} = again.()
    end
  end
end
