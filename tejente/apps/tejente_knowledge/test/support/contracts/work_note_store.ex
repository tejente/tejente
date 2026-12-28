defmodule Tejente.Knowledge.Test.Contracts.WorkNoteStoreContract do
  @moduledoc false

  defmacro __using__(_opts) do
    quote location: :keep do
      import Tejente.Knowledge.Test.Contracts.Helpers

      describe "WorkNoteStore" do
        defp add_notes(a, work_id, numbers) do
          write(a, fn tx ->
            for n <- numbers, do: :ok = a.d.work_notes.add(tx, work_note(work_id, n))
          end)
        end

        test "WK24 gives back a note as it was written, and only under its work" do
          a = adapters()
          note = work_note("w1", 1, agent: "claude", text: "Half done.")
          write(a, &(:ok = a.d.work_notes.add(&1, note)))

          assert same_instants(a.d.work_notes.get(a.d.scope, "w1", note.id)) ==
                   same_instants(note)

          assert a.d.work_notes.get(a.d.scope, "w2", note.id) == nil
          assert a.d.work_notes.get(a.d.scope, "w1", "nope") == nil
          assert a.d.work_notes.count(a.d.scope, "w1") == 1
          assert a.d.work_notes.count(a.d.scope, "w2") == 0
        end

        test "WK25 pages give every note once, newest first, also when one is added between two pages" do
          a = adapters()
          add_notes(a, "w1", 1..5)
          add_notes(a, "w2", 1..2)

          page = &(a.d.work_notes.page(a.d.scope, "w1", &1, 2) |> Enum.map(fn n -> n.n end))
          assert page.(nil) == [5, 4]
          add_notes(a, "w1", 6..6)
          assert page.(4) == [3, 2]
          assert page.(2) == [1]
          assert page.(1) == []
          assert page.(nil) == [6, 5]
        end

        test "WK26 removing deletes the text and keeps who wrote it and when, and who removed it" do
          a = adapters()
          add_notes(a, "w1", 1..2)
          note = a.d.work_notes.get(a.d.scope, "w1", "note_w1_1")

          write(a, &(:ok = a.d.work_notes.remove(&1, note.id, "marta", day(5))))

          assert %{text: nil, removed_by: "marta", author: "ana", n: 1} =
                   removed = a.d.work_notes.get(a.d.scope, "w1", note.id)

          assert same_instants(removed.removed_at) == same_instants(day(5))
          assert a.d.work_notes.count(a.d.scope, "w1") == 2
          assert [%{text: "Note 2"}, %{text: nil}] = a.d.work_notes.page(a.d.scope, "w1", nil, 10)
        end

        test "WK27 keeps the notes of each network apart" do
          a = adapters()
          other = other_scope(a)
          add_notes(a, "w1", 1..1)

          assert a.d.work_notes.get(other, "w1", "note_w1_1") == nil
          assert a.d.work_notes.count(other, "w1") == 0
          assert a.d.work_notes.page(other, "w1", nil, 10) == []

          other_tx = Tejente.Knowledge.Shared.Domain.Tx.new(other, ["regulations"])
          :ok = a.d.work_notes.remove(other_tx, "note_w1_1", "eve", day(9))
          assert %{removed_by: nil} = a.d.work_notes.get(a.d.scope, "w1", "note_w1_1")
        end

        test "WK24 a transaction that fails leaves no note" do
          a = adapters()

          assert_raise RuntimeError, "boom", fn ->
            a.d.uow.in_area(a.d.scope, "regulations", fn tx ->
              :ok = a.d.work_notes.add(tx, work_note("w1", 1))
              assert a.d.work_notes.count(tx, "w1") == 1
              raise "boom"
            end)
          end

          assert a.d.work_notes.count(a.d.scope, "w1") == 0
        end
      end
    end
  end
end
