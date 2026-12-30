defmodule Tejente.Knowledge.Postgres.FormsCaseTest do
  # FM39-FM46 on PostgreSQL: tries that really run at the same time, and what is left in the tables and the
  # logs once a submission became a case.
  use ExUnit.Case, async: false

  import Tejente.Knowledge.Test.FormCasesWorld

  alias Tejente.Knowledge.Cases.Application.{FromForm, Start}
  alias Tejente.Knowledge.ExternalSystems.Application.Deliver
  alias Tejente.Knowledge.Follows.Application.Subscribe
  alias Tejente.Knowledge.Forms.Application.{Mark, Submissions}
  alias Tejente.Knowledge.Shared.Infrastructure.Repo
  alias Tejente.Knowledge.Test.InMemory.Sender
  alias Tejente.Knowledge.Test.Postgres
  alias Tejente.Knowledge.Work.Application.Close

  @moduletag :postgres

  defmodule Crashed do
    @moduledoc "The server dies between storing the submission and opening its case."
    def open(_d, _id, _opts), do: {:ok, :nothing}
  end

  setup_all do: Postgres.real_connections()

  setup do
    w = world()
    w = %{w | d: struct!(w.d, Postgres.empty_stores())}
    {:ok, w: w, wf: workflow!(w, "hr", phases())}
  end

  defp at_once(funs), do: funs |> Enum.map(&Task.async/1) |> Task.await_many(30_000)

  # the tables of the schema that hold `text` in any column of any row
  defp holding(text) do
    %{rows: tables} =
      Repo.query!(
        "SELECT table_name FROM information_schema.tables WHERE table_schema = 'knowledge' AND table_type = 'BASE TABLE'"
      )

    for [table] <- tables,
        %{rows: [[found]]} =
          Repo.query!(
            "SELECT count(*) FROM knowledge.\"#{table}\" AS t WHERE strpos(t::text, $1) > 0",
            [text]
          ),
        found > 0,
        do: table
  end

  defp crashed(w), do: %{w | d: %{w.d | case_opener: Crashed}}

  test "FM39 a crash between storing and opening leaves it retryable, and two tries open one case",
       %{w: w, wf: wf} do
    form = form!(w, wf)

    for _round <- 1..5 do
      {:ok, %{submission_id: sid}} = submit(crashed(w), "outsider", form)
      assert %{case_id: nil, state: :received} = stored(w, sid)
      before = length(cases(w))

      results = at_once(for _ <- 1..2, do: fn -> FromForm.open(w.d, sid, %{}) end)

      assert Enum.all?(results, &match?({:ok, _}, &1))
      assert length(cases(w)) == before + 1
      assert %{state: :processed, case_id: id} = stored(w, sid)
      assert id != nil

      handoffs = Repo.query!("SELECT count(*) FROM knowledge.handoffs").rows
      assert handoffs == [[before + 1]]
    end
  end

  test "FM39 two tries of who decides at once open one case", %{w: w, wf: wf} do
    form = form!(w, wf)
    {:ok, %{submission_id: sid}} = submit(crashed(w), "outsider", form)

    results =
      at_once(
        for _ <- 1..2,
            do: fn -> Mark.run(w.d, "boss", %{request_id: req(), id: sid, mark: :process}) end
      )

    assert Enum.any?(results, &match?({:ok, _}, &1))
    assert length(cases(w)) == 1
  end

  test "FM46 no text of a submission is in any other table, event, handoff, mail or log", %{
    w: w,
    wf: wf
  } do
    form = form!(w, wf, %{highlights: ["name", "why"]})
    level = Logger.level()
    Logger.configure(level: :debug)
    on_exit(fn -> Logger.configure(level: level) end)

    data = %{
      "name" => "Zyxname",
      "why" => "Zyxlong words",
      "mail" => "zyx@example.com",
      "phone" => "+34 600123123"
    }

    log =
      ExUnit.CaptureLog.capture_log(fn ->
        {:ok, %{submission_id: sid}} = submit(w, "outsider", form, data)
        work = hd(hd(cases(w)).steps).work_id

        cmd = %{request_id: req(), id: work, outcome: :done, reason: "Asked."}

        {:ok, _} = Close.run(w.d, "boss", cmd, %{key: "b", key_id: "b", available: ["b"]})

        {:ok, _} = Submissions.run(w.d, "boss", %{id: form})
        {:ok, _} = Mark.run(w.d, "boss", %{request_id: req(), id: sid, mark: :delete})
        send(self(), {:sid, sid})
      end)

    Logger.configure(level: level)
    assert_received {:sid, sid}
    assert stored(w, sid).case_id
    assert log =~ "cases"

    for text <- ["Zyxname", "Zyxlong", "zyx@example.com", "600123123"] do
      refute log =~ text
      assert holding(text) == []
    end
  end

  test "FM46 before deleting it, only the submission holds it, also once a system was told", %{
    w: w
  } do
    system = system!(w, "doors")
    wf = workflow!(w, "doors", phases(), [%{system: system, events: [%{event: "case.started"}]}])
    form = form!(w, wf, %{highlights: ["why"]}, "doors")
    level = Logger.level()
    Logger.configure(level: :debug)
    on_exit(fn -> Logger.configure(level: level) end)

    log =
      ExUnit.CaptureLog.capture_log(fn ->
        {:ok, _} = submit(w, "outsider", form, %{"name" => "Zyxname", "why" => "Zyxwhy"})
        {:ok, _} = Deliver.run(w.d)
      end)

    Logger.configure(level: level)
    assert [%{body: body}] = Sender.sent(w.env)
    assert body =~ "Zyxwhy"
    refute log =~ "Zyx"
    assert holding("Zyxname") == ["form_submissions"]
    assert holding("Zyxwhy") == ["form_submissions"]
  end

  # the fields stored of a case or of a work, what the release before reads, and their keys
  defp fields(table, id) do
    %{rows: [[data]]} = Repo.query!("SELECT data FROM knowledge.#{table} WHERE id = $1", [id])
    {data["$s"], data["f"]}
  end

  test "FM45 what is stored of them has the shape of a case started by hand, the network its author",
       %{w: w, wf: wf} do
    by_hand_wf = workflow!(w, "doors", phases())
    cmd = %{request_id: "hand", id: by_hand_wf, name: "By hand"}
    {:ok, by_hand} = Start.run(w.d, "boss", cmd)
    form = form!(w, wf)
    {:ok, %{submission_id: sid}} = submit(w, "outsider", form)
    %{case_id: case_id} = stored(w, sid)
    [%{work_id: work_id}] = w.d.cases.get(w.d.scope, case_id).steps

    for {table, ours, theirs} <- [
          {"cases", case_id, by_hand.case_id},
          {"work_items", work_id, by_hand.work_id}
        ] do
      {type, stored} = fields(table, ours)
      {^type, by_member} = fields(table, theirs)
      assert Enum.sort(Map.keys(stored)) == Enum.sort(Map.keys(by_member))
      assert stored["author"] == "system"
    end
  end

  @told ~w(case.started case.advanced case.finished work.created work.assigned work.closed)

  # what the system of the area and who follows its workflow were told of a case, in order
  defp heard(case_id) do
    %{rows: notices} =
      Repo.query!(
        "SELECT event FROM knowledge.external_deliveries WHERE case_id = $1 ORDER BY number",
        [case_id]
      )

    %{rows: mails} =
      Repo.query!(
        "SELECT data FROM knowledge.workflow_mail WHERE strpos(data::text, $1) > 0 ORDER BY seq",
        [case_id]
      )

    {List.flatten(notices), Enum.map(mails, fn [data] -> data end)}
  end

  for {label, count} <- [born_on_the_second_phase: 2, born_ended: 1] do
    test "FM43 #{label}: told as a case started and closed by hand, to systems and followers",
         %{w: w} do
      system = system!(w, "doors")
      events = Enum.map(@told, &%{event: &1})

      steps =
        if unquote(count) == 1, do: [Map.delete(hd(phases()), :next)], else: phases()

      wf = workflow!(w, "doors", steps, [%{system: system, events: events}])
      {:ok, _} = Subscribe.run(w.d, "boss", %{request_id: req(), area: "doors", events: events})

      {:ok, by_hand} = Start.run(w.d, "boss", %{request_id: req(), id: wf, name: "By hand"})
      cmd = %{request_id: req(), id: by_hand.work_id, outcome: :done, reason: "Asked."}
      {:ok, _} = Close.run(w.d, "boss", cmd, %{key: "b", key_id: "b", available: ["b"]})
      {notices, mails} = heard(by_hand.case_id)
      assert "work.closed" in notices
      assert length(mails) > 2

      form = form!(w, wf, %{completes_first_phase: true}, "doors")
      {:ok, %{submission_id: sid}} = submit(w, "outsider", form)
      {theirs, their_mails} = heard(stored(w, sid).case_id)

      assert theirs == notices
      assert Enum.map(their_mails, &told_name/1) == Enum.map(mails, &told_name/1)
    end
  end

  defp told_name(%{"f" => f}), do: told_name(f)
  defp told_name(%{"$am" => m}), do: told_name(m)
  defp told_name(%{"name" => %{"$a" => name}}), do: name
  defp told_name(%{"name" => name}), do: name

  # what a completed first phase leaves that no work by hand has: nobody was ever assigned to it
  test "FM45 the work a submission completes is stored as one closed by hand, with nobody assigned",
       %{w: w, wf: wf} do
    by_hand_wf = workflow!(w, "doors", phases())
    {:ok, by_hand} = Start.run(w.d, "boss", %{request_id: req(), id: by_hand_wf, name: "Hand"})
    cmd = %{request_id: req(), id: by_hand.work_id, outcome: :done, reason: "Asked."}
    {:ok, _} = Close.run(w.d, "boss", cmd, %{key: "b", key_id: "b", available: ["b"]})

    form = form!(w, wf, %{completes_first_phase: true})
    {:ok, %{submission_id: sid}} = submit(w, "outsider", form)
    [first, second] = w.d.cases.get(w.d.scope, stored(w, sid).case_id).steps

    {type, closed} = fields("work_items", first.work_id)
    {^type, by_member} = fields("work_items", by_hand.work_id)
    assert Enum.sort(Map.keys(closed)) == Enum.sort(Map.keys(by_member))
    assert %{"author" => "system", "assignees" => []} = closed
    assert {_, %{"author" => "system"}} = fields("work_items", second.work_id)

    assert %{author: "system", state: :done, assignees: []} =
             w.d.work.get(w.d.scope, first.work_id)
  end

  test "FM41 the database keeps the codes of a form apart", %{w: w, wf: wf} do
    form = form!(w, wf)
    {:ok, _} = submit(w, "outsider", form)
    {:ok, %{submission_id: sid}} = submit(crashed(w), "outsider", form)

    [[code]] =
      Repo.query!("SELECT case_code FROM knowledge.form_submissions WHERE case_code IS NOT NULL").rows

    assert_raise Postgrex.Error, ~r/form_submissions_case_code/, fn ->
      Repo.query!("UPDATE knowledge.form_submissions SET case_code = $1 WHERE id = $2", [
        code,
        sid
      ])
    end
  end
end
