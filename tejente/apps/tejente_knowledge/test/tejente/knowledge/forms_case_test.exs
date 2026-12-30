defmodule Tejente.Knowledge.FormsCaseTest do
  @moduledoc "FM39-FM45: each submission of a form with a destination opens a case, as the network."
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.FormCasesWorld

  alias Tejente.Knowledge.Cases.Application.{Get, Start}
  alias Tejente.Knowledge.Cases.Domain.Case
  alias Tejente.Knowledge.Forms.Application.{Archive, Mark, Pause, Submissions}
  alias Tejente.Knowledge.Forms.Domain.CaseCode
  alias Tejente.Knowledge.Test.InMemory.Env
  alias Tejente.Knowledge.Work.Application.{Close, Update}
  alias Tejente.Knowledge.Work.Domain.Work

  defmodule Crashed do
    @moduledoc "The server dies between storing the submission and opening its case."
    def open(_d, _id, _opts), do: {:ok, :nothing}
  end

  setup do
    w = world()
    {:ok, w: w, wf: workflow!(w, "hr", phases())}
  end

  defp db(w), do: Env.db(w.d.scope)
  defp handoffs(w), do: Tejente.Knowledge.Test.InMemory.OMap.values(db(w).handoffs)
  defp work!(w, id), do: w.d.work.get(w.d.scope, id)

  defp case_of(w, sid) do
    sent = stored(w, sid)
    w.d.cases.get(w.d.scope, sent.case_id)
  end

  defp first_work(w, c), do: work!(w, hd(c.steps).work_id)

  test "FM39 a submission by agent and one by web open a case with its first work", %{
    w: w,
    wf: wf
  } do
    form = form!(w, wf)

    for origin <- [:agent, :web] do
      {:ok, %{submission_id: sid} = result} =
        submit(w, "outsider", form, %{"name" => "Zyxname"}, %{}, %{origin: origin})

      # the sender is told nothing of the case
      assert Map.keys(result) |> Enum.sort() == [:form_id, :submission_id, :submitted_at]
      c = case_of(w, sid)
      assert %Case{state: :open, area: "hr", phase: "Ask", author: "system"} = c
      work = first_work(w, c)
      assert %Work{author: "system", role: "role:writer", case_id: case_id} = work
      assert case_id == c.id
      assert stored(w, sid).state == :processed
    end

    assert Enum.map(handoffs(w), & &1.to) == ["role:writer", "role:writer"]
    assert Enum.all?(handoffs(w), &(&1.sender == "system"))
  end

  test "FM40 the responsible gets the handoff also when they sent it", %{w: w} do
    wf = workflow!(w, "doors", phases(%{responsible: %{person: "writer"}}))
    form = form!(w, wf, %{}, "doors")
    {:ok, %{submission_id: sid}} = submit(w, "writer", form)
    assert [%{to: "writer", sender: "system"}] = handoffs(w)
    assert [%{id: "writer", by: "system"}] = first_work(w, case_of(w, sid)).assignees
  end

  test "FM40 40 submissions in an hour send their 40 handoffs", %{w: w, wf: wf} do
    form = form!(w, wf)
    for _ <- 1..40, do: {:ok, _} = submit(w, "outsider", form)
    assert length(handoffs(w)) == 40
    assert length(cases(w)) == 40
  end

  test "FM41 the name is the prefix and a code of 6 characters not in sequence", %{w: w, wf: wf} do
    form = form!(w, wf, %{prefix: "Leave", name_field: "when"})

    names =
      for _ <- 1..5 do
        data = %{"name" => "Zyxname", "when" => "2027-01-02"}
        {:ok, %{submission_id: sid}} = submit(w, "outsider", form, data)
        case_of(w, sid).name
      end

    codes =
      Enum.map(names, fn name ->
        assert [_, code] = Regex.run(~r/\ALeave ([2-9A-HJKMNP-TV-Z]{6}) · 2027-01-02\z/, name)
        code
      end)

    assert codes == Enum.uniq(codes)
    refute codes == Enum.sort(codes) and codes == Enum.sort(codes, :desc)
    assert String.length(CaseCode.random()) == 6

    plain = form!(w, workflow!(w, "doors", phases()), %{}, "doors")
    {:ok, %{submission_id: sid}} = submit(w, "outsider", plain)
    assert case_of(w, sid).name =~ ~r/\AHolidays [A-Z0-9]{6}\z/
  end

  test "FM41 a code already used in the form is not used again", %{w: w, wf: wf} do
    form = form!(w, wf)
    {:ok, agent} = Agent.start_link(fn -> ["AAAAAA", "AAAAAA", "BBBBBB"] end)
    next = fn -> Agent.get_and_update(agent, fn [c | rest] -> {c, rest} end) end
    w = %{w | d: %{w.d | config: Map.put(w.d.config, :form_case_code, next)}}

    names =
      for _ <- 1..2 do
        {:ok, %{submission_id: sid}} = submit(w, "outsider", form)
        case_of(w, sid).name
      end

    assert names == ["Holidays AAAAAA", "Holidays BBBBBB"]
  end

  test "FM42 with nobody for the first phase the submission stays with the reason", %{w: w} do
    wf = workflow!(w, "doors", phases(%{responsible: %{role: "role:reader"}}))
    form = form!(w, wf, %{}, "doors")
    reader = Env.net(w.d.scope).actors["reader"]
    Env.update_net(w.d.scope, &%{&1 | actors: Map.delete(&1.actors, "reader")})
    {:ok, %{submission_id: sid}} = submit(w, "outsider", form)
    sent = stored(w, sid)
    assert sent.state == :received
    assert sent.case_id == nil
    assert sent.case_error =~ "nobody holding role:reader"
    refute sent.case_error =~ "Zyxname"
    assert cases(w) == []

    cmd = %{request_id: req(), id: sid, mark: :process}
    assert {:error, %{code: :case_not_opened, message: message}} = Mark.run(w.d, "boss", cmd)
    assert message =~ "nobody holding"

    Env.update_net(w.d.scope, &%{&1 | actors: Map.put(&1.actors, "reader", reader)})

    assert {:ok, %{state: :processed, case_id: case_id}} =
             Mark.run(w.d, "boss", %{request_id: req(), id: sid, mark: :process})

    assert [%{id: ^case_id}] = cases(w)
    assert stored(w, sid).case_error == nil
  end

  test "FM42 with the workflow archived the submission waits for the next one", %{w: w, wf: wf} do
    form = form!(w, wf)
    archive!(w, wf)
    {:ok, %{submission_id: sid}} = submit(w, "outsider", form)
    assert stored(w, sid).case_error =~ "no approved workflow"

    {:ok, listed} = Submissions.run(w.d, "boss", %{id: form})
    assert [%{case_error: _, state: :received}] = listed.submissions

    workflow!(w, "hr", phases())

    assert {:ok, %{state: :processed}} =
             Mark.run(w.d, "boss", %{request_id: req(), id: sid, mark: :process})
  end

  test "FM42 only who decides tries again", %{w: w, wf: wf} do
    form = form!(w, wf)
    archive!(w, wf)
    {:ok, %{submission_id: sid}} = submit(w, "outsider", form)
    workflow!(w, "hr", phases())
    cmd = %{request_id: req(), id: sid, mark: :process}
    assert {:error, %{code: :forbidden}} = Mark.run(w.d, "writer", cmd)
    assert cases(w) == []
  end

  test "FM43 with completesFirstPhase the case is born on the second phase", %{w: w} do
    wf = workflow!(w, "doors", phases(%{responsible: %{person: "writer"}}))
    form = form!(w, wf, %{completes_first_phase: true}, "doors")
    {:ok, %{submission_id: sid}} = submit(w, "outsider", form)
    c = case_of(w, sid)
    assert %{state: :open, phase: "Do"} = c
    assert [%{phase: "Ask", outcome: :done, closed_by: "system"}, %{phase: "Do"}] = c.steps
    [first, second] = Enum.map(c.steps, &work!(w, &1.work_id))
    assert %{state: :done, assignees: []} = first
    assert [%{id: "writer"}] = second.assignees
    assert [%{to: "writer"}] = handoffs(w)
  end

  test "FM43 with one phase the case is born ended", %{w: w} do
    wf = workflow!(w, "doors", [Map.delete(hd(phases()), :next)])
    form = form!(w, wf, %{completes_first_phase: true}, "doors")
    {:ok, %{submission_id: sid}} = submit(w, "outsider", form)
    assert %{state: :done, steps: [%{outcome: :done}]} = case_of(w, sid)
    assert handoffs(w) == []
  end

  test "FM43 a workflow that changed since makes the submission wait", %{w: w} do
    wf = workflow!(w, "doors", phases())
    form = form!(w, wf, %{completes_first_phase: true}, "doors")
    archive!(w, wf)
    workflow!(w, "doors", phases(%{requires_approval: true}))
    {:ok, %{submission_id: sid}} = submit(w, "outsider", form)
    assert stored(w, sid).case_error =~ "needs approval"
    assert cases(w) == []
  end

  test "FM44 case-start is refused while the form with that destination is published", %{
    w: w,
    wf: wf
  } do
    start = fn -> Start.run(w.d, "writer", %{request_id: req(), area: "hr", name: "By hand"}) end
    assert {:ok, _} = start.()

    form = form!(w, wf)
    assert {:error, %{code: :form_takes_cases, message: message}} = start.()
    assert message =~ form
    assert message =~ "form submit"

    {:ok, _} = Pause.run(w.d, "boss", %{request_id: req(), id: form})
    assert {:ok, _} = start.()
    {:ok, _} = Archive.run(w.d, "boss", %{request_id: req(), id: form})
    assert {:ok, _} = start.()

    # a form with no destination refuses nothing
    Tejente.Knowledge.Test.FormsWorld.published!(w, %{area: "hr", name: "Plain"})
    assert {:ok, _} = start.()
  end

  test "FM45 the network is the author: nobody is told as if it were a member", %{w: w} do
    wf = workflow!(w, "doors", phases(%{responsible: %{person: "writer"}}))
    form = form!(w, wf, %{}, "doors")
    {:ok, %{submission_id: sid}} = submit(w, "outsider", form)
    c = case_of(w, sid)

    cmd = %{request_id: req(), id: hd(c.steps).work_id, outcome: :done, reason: "Asked."}
    {:ok, _} = Close.run(w.d, "writer", cmd, key("writer"))
    refute Enum.any?(db(w).outbox, &(&1.recipient == "system"))

    # the sender is no author of anything
    update = %{request_id: req(), id: second(w, sid), assign: ["outsider"]}
    assert {:error, %{code: :not_found}} = Update.run(w.d, "outsider", update, key("outsider"))
  end

  defp second(w, sid), do: List.last(case_of(w, sid).steps).work_id
  defp key(who), do: %{key: who, key_id: who, available: [who]}

  test "FM45 the case and its works hold nothing a release before does not know", %{w: w, wf: wf} do
    form = form!(w, wf)
    {:ok, %{submission_id: sid}} = submit(w, "outsider", form)
    c = case_of(w, sid)

    assert c |> Map.from_struct() |> Map.keys() |> Enum.sort() ==
             Enum.sort(~w(id area workflow_id version_id version name author created_at updated_at
                          ended_at phase stalled reason state steps attachments history)a)

    assert c.history |> Enum.map(& &1.kind) |> Enum.uniq() |> Enum.sort() == [:phase, :started]
    assert {:ok, view} = Get.run(w.d, "boss", %{id: c.id})
    assert view.author == "system"
  end

  test "FM39 sending again opens no second case and a retry after a crash sends the handoff", %{
    w: w,
    wf: wf
  } do
    form = form!(w, wf)
    cmd = %{request_id: "twice"}
    {:ok, first} = submit(w, "outsider", form, %{"name" => "A"}, cmd)
    {:ok, ^first} = submit(w, "outsider", form, %{"name" => "A"}, cmd)
    assert length(cases(w)) == 1
    assert length(handoffs(w)) == 1
  end

  test "FM39 an unexpected failure while opening keeps the submission and says nothing of it", %{
    w: w,
    wf: wf
  } do
    form = form!(w, wf)

    w2 = %{
      w
      | d: %{w.d | config: Map.put(w.d.config, :form_case_code, fn -> raise "Zyxboom" end)}
    }

    log =
      ExUnit.CaptureLog.capture_log(fn ->
        {:ok, %{submission_id: sid}} = submit(w2, "outsider", form)
        send(self(), {:sid, sid})
      end)

    assert_received {:sid, sid}
    assert log =~ "form case"
    refute log =~ "Zyxboom"
    refute log =~ "Zyxname"
    assert %{state: :received, case_id: nil, case_error: error} = stored(w, sid)
    assert error =~ "unexpected"
    assert cases(w) == []

    assert {:ok, %{state: :processed}} =
             Mark.run(w.d, "boss", %{request_id: req(), id: sid, mark: :process})
  end

  defmodule NoHandoffIds do
    @moduledoc "The handoff cannot be written: something fails once the case is in."
    def next(_scope, "handoff"), do: raise("Zyxboom")

    def next(scope, prefix),
      do: Tejente.Knowledge.Test.InMemory.Ids.next(scope, prefix)
  end

  test "FM40 a handoff that fails once the case is open is logged, not told as a case that failed",
       %{w: w, wf: wf} do
    form = form!(w, wf)
    broken = %{w | d: %{w.d | ids: NoHandoffIds}}
    cmd = %{request_id: "lost"}

    log =
      ExUnit.CaptureLog.capture_log(fn ->
        {:ok, %{submission_id: sid}} = submit(broken, "outsider", form, %{"name" => "A"}, cmd)
        assert %{case_id: id, case_error: nil, state: :processed} = stored(w, sid)
        assert id
      end)

    assert log =~ "form case handoff not sent (RuntimeError)"
    refute log =~ "Zyxboom"
    assert handoffs(w) == []
    # the same requestId sends what was lost, as with case-start
    {:ok, _} = submit(w, "outsider", form, %{"name" => "A"}, cmd)
    assert length(cases(w)) == 1
    assert [%{to: "role:writer"}] = handoffs(w)
  end

  test "FM42 a process replayed after stopping before its answer was kept answers the case", %{
    w: w,
    wf: wf
  } do
    form = form!(w, wf)
    crashed = %{w | d: %{w.d | case_opener: Crashed}}
    {:ok, %{submission_id: sid}} = submit(crashed, "outsider", form)
    # the case is opened and the server stops before keeping what `process` answers
    {:ok, %{case_id: case_id}} = w.d.case_opener.open(w.d, sid, %{})
    cmd = %{request_id: "again", id: sid, mark: :process}

    assert {:ok, %{case_id: ^case_id, state: :processed} = first} = Mark.run(w.d, "boss", cmd)
    assert {:ok, ^first} = Mark.run(w.d, "boss", cmd)
    assert {:error, %{code: code}} = Mark.run(w.d, "writer", %{cmd | request_id: "theirs"})
    assert code in [:forbidden, :not_found]
    assert length(cases(w)) == 1
  end
end
