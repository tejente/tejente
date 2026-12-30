defmodule Tejente.Knowledge.FormsBesideTest do
  @moduledoc """
  FM47-FM49: the data beside the work and the case, only to who may read the submission: who decides in the
  area, and whoever has a work of that case while it is open. Checked each time it is read.
  """
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.FormCasesWorld

  alias Tejente.Knowledge.Cases.Application.{Attach, Cancel, Get, Search}
  alias Tejente.Knowledge.Forms.Application.{Beside, GetSubmission, Mark}
  alias Tejente.Knowledge.Test.InMemory.Env
  alias Tejente.Knowledge.Work.Application.{Close, Update}
  alias Tejente.Knowledge.Work.Application.Get, as: WorkGet
  alias Tejente.Knowledge.Work.Application.Search, as: WorkSearch

  @data %{"name" => "Zyxname", "why" => "Zyxwhy", "mail" => "zyx@example.com"}

  setup do
    w = world()
    # first phase of the person `reader`, second of the role writer
    wf =
      workflow!(w, "hr", [
        %{
          name: "Ask",
          responsible: %{person: "reader"},
          closes: "Asked",
          work_title: "Ask {case}",
          next: "Do"
        },
        %{
          name: "Do",
          responsible: %{role: "role:writer"},
          closes: "Done",
          work_title: "Do {case}"
        }
      ])

    form = form!(w, wf, %{highlights: ["why"]})
    {:ok, %{submission_id: sid}} = submit(w, "outsider", form, @data)
    case_id = stored(w, sid).case_id
    [step] = w.d.cases.get(w.d.scope, case_id).steps
    {:ok, w: w, sid: sid, case_id: case_id, work: step.work_id, form: form}
  end

  defp key(who), do: %{key: who, key_id: who, available: [who], decide: true}

  defp work_view(w, who, id) do
    {:ok, view} = WorkGet.run(w.d, who, %{id: id})
    view
  end

  defp case_view(w, who, id) do
    {:ok, view} = Get.run(w.d, who, %{id: id})
    view
  end

  defp reads?(view), do: inspect(view, limit: :infinity, printable_limit: :infinity) =~ "Zyxwhy"

  # what `who` gets from the work, the case and the submission itself
  defp seen(w, who, c) do
    for {name, value} <- [
          work: work_view(w, who, c.work),
          case: case_view(w, who, c.case_id),
          submission: GetSubmission.run(w.d, who, %{id: c.sid})
        ],
        into: %{},
        do: {name, reads?(value)}
  end

  @all %{work: true, case: true, submission: true}
  @none %{work: false, case: false, submission: false}

  test "FM47 work get and case-get show the highlighted fields to who decides and who has the work",
       %{w: w} = c do
    for who <- ["boss", "reader"] do
      view = work_view(w, who, c.work)
      assert %{came_by_form: true, fields: [field], notice: notice} = view.form
      assert field == %{key: "why", label: "Why", value: "Zyxwhy"}
      assert notice =~ "data from outside"
      assert view.form.submission_id == c.sid
      assert case_view(w, who, c.case_id).form == view.form
    end

    # nothing of the other fields is beside the work: it is in the submission
    refute inspect(work_view(w, "reader", c.work)) =~ "Zyxname"
    assert {:ok, %{data: data}} = GetSubmission.run(w.d, "reader", %{id: c.sid})
    assert data["name"] == "Zyxname"

    # and nothing is copied
    work = w.d.work.get(w.d.scope, c.work)
    refute inspect(work) =~ "Zyx"
    refute inspect(w.d.cases.get(w.d.scope, c.case_id)) =~ "Zyx"
  end

  test "FM48 who only sees the area is told that it came by a form, and nothing else",
       %{w: w} = c do
    assert seen(w, "writer", c) == @none
    view = work_view(w, "writer", c.work)
    assert view.form == %{came_by_form: true}
    assert case_view(w, "writer", c.case_id).form == %{came_by_form: true}

    assert {:error, %{code: :forbidden}} = GetSubmission.run(w.d, "writer", %{id: c.sid})
    assert {:error, %{code: :not_found}} = GetSubmission.run(w.d, "outsider", %{id: c.sid})

    for {use_case, cmd} <- [{Search, %{text: "Zyxwhy"}}, {WorkSearch, %{text: "Zyxwhy"}}],
        who <- ["writer", "reader", "boss"] do
      {:ok, result} = use_case.run(w.d, who, cmd)
      assert result.total == 0
      {:ok, all} = use_case.run(w.d, who, %{})
      refute inspect(all, limit: :infinity) =~ "Zyx"
    end
  end

  test "FM49 the right ends when the work closes and passes with the next one", %{w: w} = c do
    assert seen(w, "reader", c) == @all
    assert seen(w, "writer", c) == @none

    cmd = %{request_id: req(), id: c.work, outcome: :done, reason: "Asked."}
    {:ok, %{case: %{next_work_id: next}}} = Close.run(w.d, "reader", cmd, key("reader"))

    assert seen(w, "reader", c) == @none
    # the holder of the role of the open phase
    assert work_view(w, "writer", next).form.fields
    assert case_view(w, "writer", c.case_id).form.fields
    assert {:ok, _} = GetSubmission.run(w.d, "writer", %{id: c.sid})

    Env.update_net(w.d.scope, fn net ->
      update_in(net.actors["writer"].roles, fn _ -> ["role:other"] end)
    end)

    assert {:error, _} = GetSubmission.run(w.d, "writer", %{id: c.sid})
  end

  test "FM49 a work given to another takes the right with it", %{w: w} = c do
    cmd = %{request_id: req(), id: c.work, assign: ["writer"], unassign: ["reader"]}
    {:ok, _} = Update.run(w.d, "boss", cmd, key("boss"))
    assert seen(w, "reader", c) == @none
    assert seen(w, "writer", c) == @all
  end

  test "FM49 a cancelled case leaves it to who decides", %{w: w} = c do
    cmd = %{request_id: req(), id: c.case_id, reason: "No."}
    {:ok, _} = Cancel.run(w.d, "boss", cmd)
    assert seen(w, "reader", c) == @none
    assert seen(w, "boss", c) == @all
  end

  test "FM49 hanging a work of one's own from the case gives no right", %{w: w} = c do
    {:ok, %{work_id: mine}} =
      Tejente.Knowledge.Work.Application.Create.run(
        w.d,
        "writer",
        %{request_id: req(), area: "hr", title: "Mine", assign: ["writer"]},
        key("writer")
      )

    target = %{type: :work, id: mine}

    {:ok, _} =
      Attach.run(w.d, "writer", %{request_id: req(), id: c.case_id, target: target})

    assert seen(w, "writer", c) == @none
    assert work_view(w, "writer", mine)[:form] == nil
  end

  test "FM50 after submission-delete no answer shows it and the case stays", %{w: w} = c do
    {:ok, _} = Mark.run(w.d, "boss", %{request_id: req(), id: c.sid, mark: :delete})

    for who <- ["boss", "reader"] do
      assert work_view(w, who, c.work).form.state == :deleted
      refute Map.has_key?(work_view(w, who, c.work).form, :fields)
      refute reads?(case_view(w, who, c.case_id))
      assert {:ok, view} = GetSubmission.run(w.d, who, %{id: c.sid})
      refute inspect(view) =~ "Zyx"
    end

    assert %{state: :open} = w.d.cases.get(w.d.scope, c.case_id)
  end

  test "FM48 ids that are no text do not raise", %{w: w} do
    for id <- [<<255>>, "a\0b", nil, 7] do
      assert {:error, %{code: :not_found}} = GetSubmission.run(w.d, "boss", %{id: id})
      assert {:error, %{code: :not_found}} = Beside.run(w.d, "boss", %{case_id: id})
    end
  end
end
