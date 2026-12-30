defmodule Tejente.Knowledge.FormsSpamTest do
  @moduledoc """
  FM52: marking submissions as spam cancels their cases only when nobody has started or changed them, and
  several are listed before anything is done.
  """
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.FormCasesWorld

  alias Tejente.Knowledge.Forms.Application.{Mark, Spam}
  alias Tejente.Knowledge.Work.Application.{AddNote, Close, Update}

  setup do
    w = world()
    wf = workflow!(w, "hr", phases(%{responsible: %{person: "writer"}}))
    {:ok, w: w, form: form!(w, wf)}
  end

  defp key(who), do: %{key: who, key_id: who, available: [who], decide: true}

  defp sent!(w, form) do
    {:ok, %{submission_id: sid}} = submit(w, "outsider", form)
    sid
  end

  defp case_of(w, sid), do: w.d.cases.get(w.d.scope, stored(w, sid).case_id)
  defp work_of(w, sid), do: hd(case_of(w, sid).steps).work_id
  defp spam(w, ids, extra \\ %{}), do: Spam.run(w.d, "boss", Map.merge(cmd(ids), extra))
  defp cmd(ids), do: %{request_id: req(), ids: ids}

  # the ways somebody touches a case
  defp start(w, sid),
    do:
      Update.run(
        w.d,
        "writer",
        %{request_id: req(), id: work_of(w, sid), state: :in_progress},
        key("writer")
      )

  defp note(w, sid),
    do:
      AddNote.run(
        w.d,
        "writer",
        %{request_id: req(), id: work_of(w, sid), note: "Seen."},
        key("writer")
      )

  defp close(w, sid),
    do:
      Close.run(
        w.d,
        "writer",
        %{request_id: req(), id: work_of(w, sid), outcome: :done, reason: "Ok."},
        key("writer")
      )

  defp edit(w, sid),
    do:
      Update.run(
        w.d,
        "boss",
        %{request_id: req(), id: work_of(w, sid), title: "Other"},
        key("boss")
      )

  test "FM52 one marked as spam cancels its case, with its work", %{w: w, form: form} do
    sid = sent!(w, form)
    cmd = %{request_id: req(), id: sid, mark: :spam}
    assert {:ok, %{state: :spam, case: :cancelled}} = first = Mark.run(w.d, "boss", cmd)
    assert %{state: :cancelled} = case_of(w, sid)
    assert w.d.work.get(w.d.scope, work_of(w, sid)).state == :obsolete
    assert Mark.run(w.d, "boss", cmd) == first
  end

  test "FM52 a case somebody touched is left alone and said so", %{w: w, form: form} do
    touched =
      for move <- [&start/2, &note/2, &close/2, &edit/2] do
        sid = sent!(w, form)
        {:ok, _} = move.(w, sid)
        sid
      end

    fresh = sent!(w, form)

    assert {:ok, %{submissions: listed, preview: true}} = spam(w, touched ++ [fresh])
    assert Enum.map(listed, & &1.case) == [:left, :left, :left, :left, :cancel]
    # listing changes nothing
    assert Enum.all?(touched ++ [fresh], &(stored(w, &1).state == :processed))
    assert case_of(w, fresh).state == :open

    assert {:ok, %{submissions: done}} = spam(w, touched ++ [fresh], %{confirm: true})
    assert Enum.map(done, & &1.case) == [:left, :left, :left, :left, :cancelled]
    assert Enum.all?(touched ++ [fresh], &(stored(w, &1).state == :spam))
    assert Enum.map(touched, &case_of(w, &1).state) == [:open, :open, :open, :open]
    assert case_of(w, fresh).state == :cancelled

    # those already marked are told as they are
    assert {:ok, %{submissions: again}} = spam(w, [fresh], %{confirm: true})
    assert [%{state: :spam}] = again
  end

  test "FM52 a batch replayed answers what it did", %{w: w, form: form} do
    touched = sent!(w, form)
    {:ok, _} = note(w, touched)
    cmd = Map.put(cmd([sent!(w, form), touched]), :confirm, true)

    assert {:ok, %{submissions: [%{case: :cancelled}, %{case: :left}]}} =
             first = Spam.run(w.d, "boss", cmd)

    assert Spam.run(w.d, "boss", cmd) == first
  end

  test "FM52 only who decides lists or marks, every id of theirs or none", %{w: w, form: form} do
    sid = sent!(w, form)

    assert {:error, %{code: :forbidden}} = Spam.run(w.d, "writer", cmd([sid]))
    assert {:error, %{code: :not_found}} = spam(w, [sid, "submission_none"], %{confirm: true})
    assert stored(w, sid).state == :processed
    assert {:error, %{code: :not_found}} = spam(w, [<<255>>])
    assert {:error, %{code: :invalid_input}} = spam(w, [])
    assert {:error, %{code: :invalid_input}} = spam(w, Enum.map(1..101, &"#{sid}-#{&1}"))
    assert {:error, %{code: :invalid_input}} = spam(w, "sid")
  end
end
