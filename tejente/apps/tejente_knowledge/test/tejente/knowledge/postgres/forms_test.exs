defmodule Tejente.Knowledge.Postgres.FormsTest do
  # FM on PostgreSQL: calls that really run at the same time, on separate connections, and what is left in
  # the tables once a submission is removed.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog, only: [with_log: 1]
  import Tejente.Knowledge.Test.FormsWorld

  alias Tejente.Knowledge.Forms.Application.{
    LinkCreate,
    Mark,
    Pause,
    PurgeSpam,
    Submissions,
    SubmitByLink,
    Update
  }

  alias Tejente.Knowledge.Shared.Infrastructure.Repo
  alias Tejente.Knowledge.Test.InMemory.Clock
  alias Tejente.Knowledge.Test.Postgres

  @moduletag :postgres

  setup_all do: Postgres.real_connections()

  setup do
    w = world()
    %{w: %{w | d: struct!(w.d, Postgres.empty_stores())}}
  end

  defp at_once(funs),
    do: funs |> Enum.map(&Task.async/1) |> Task.await_many(30_000)

  defp outcome({:ok, _}), do: :ok
  defp outcome({:error, %{code: code}}), do: code

  defp limit!(w, id, limit) do
    cmd = %{request_id: req(), id: id, daily_limit: limit}
    {:ok, _} = Update.run(w.d, "boss", cmd)
  end

  defp notices do
    %{rows: rows} =
      Repo.query!("SELECT count(*) FROM knowledge.notice_outbox WHERE network_id = 'acme'")

    rows |> hd() |> hd()
  end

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

  test "FM7 of two forms of an area published at the same time only one gets the place", %{w: w} do
    for round <- 1..5 do
      a = draft!(w, %{area: "open", name: "A#{round}"})
      b = draft!(w, %{area: "open", name: "B#{round}"})

      results = at_once([fn -> publish(w, "boss", a) end, fn -> publish(w, "boss", b) end])
      assert results |> Enum.map(&outcome/1) |> Enum.sort() == [:area_has_form, :ok]

      # paused, it keeps the place against both
      [{_, winner}] = Enum.zip(results, [a, b]) |> Enum.filter(&match?({{:ok, _}, _}, &1))
      {:ok, _} = Pause.run(w.d, "boss", %{request_id: req(), id: winner})
      loser = if winner == a, do: b, else: a
      assert outcome(publish(w, "boss", loser)) == :area_has_form

      {:ok, _} =
        Tejente.Knowledge.Forms.Application.Archive.run(w.d, "boss", %{
          request_id: req(),
          id: winner
        })
    end
  end

  test "FM16 submission 101 of a day is refused with two sending at once, and each notice goes once",
       %{w: w} do
    id = published!(w)
    for _ <- 1..99, do: sent!(w, id)
    assert notices() == 1

    results = at_once(for _ <- 1..2, do: fn -> submit(w, "outsider", id) end)
    assert results |> Enum.map(&outcome/1) |> Enum.sort() == [:daily_limit_reached, :ok]
    assert notices() == 2
    assert outcome(submit(w, "outsider", id)) == :daily_limit_reached

    %{rows: [[100]]} = Repo.query!("SELECT count(*) FROM knowledge.form_submissions")

    Clock.advance_days(w.env, 1)
    assert outcome(submit(w, "outsider", id)) == :ok
    assert notices() == 2
  end

  test "FM11 two equal submit at once leave one submission", %{w: w} do
    id = published!(w)
    cmd = %{request_id: "req-twice"}

    results =
      at_once(for _ <- 1..4, do: fn -> submit(w, "outsider", id, %{"name" => "Ana"}, cmd) end)

    assert [{:ok, _}] = Enum.uniq(results)

    assert {:ok, %{submissions: [_]}} = Submissions.run(w.d, "boss", %{id: id})
  end

  defp link!(w, form) do
    cmd = %{request_id: req(), id: form, name: "Website"}
    {:ok, %{link_id: id, token: token}} = LinkCreate.run(w.d, "boss", cmd)
    {id, token.()}
  end

  defp nonce, do: 16 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)

  defp send_by(w, token, extra \\ %{}) do
    input = %{token: token, request_id: nonce(), version: 1, data: %{"name" => "Ana"}}
    SubmitByLink.run(w.d, Map.merge(input, extra))
  end

  test "FM65 submission 101 of a link is refused with two sending at once, and each notice goes once",
       %{w: w} do
    id = published!(w)
    {_, token} = link!(w, id)
    for _ <- 1..99, do: {:ok, _} = send_by(w, token)
    assert notices() == 1

    results = at_once(for _ <- 1..2, do: fn -> send_by(w, token) end)
    assert results |> Enum.map(&outcome/1) |> Enum.sort() == [:daily_limit_reached, :ok]
    assert notices() == 2
    assert outcome(send_by(w, token)) == :daily_limit_reached

    %{rows: [[100]]} = Repo.query!("SELECT count(*) FROM knowledge.form_submissions")
    # the members' day of the form was not spent
    %{rows: [[0]]} = Repo.query!("SELECT count(*) FROM knowledge.form_days")

    Clock.advance_days(w.env, 1)
    assert outcome(send_by(w, token)) == :ok
    assert notices() == 2
  end

  test "FM67 equal sends by a link at once leave one submission", %{w: w} do
    id = published!(w)
    {_, token} = link!(w, id)
    cmd = %{request_id: nonce()}

    results = at_once(for _ <- 1..4, do: fn -> send_by(w, token, cmd) end)
    assert [{:ok, _}] = Enum.uniq(results)
    %{rows: [[1]]} = Repo.query!("SELECT count(*) FROM knowledge.form_submissions")
  end

  test "FM59 of two links made at once past nine only one is the tenth", %{w: w} do
    id = published!(w)
    for _ <- 1..9, do: link!(w, id)
    cmd = fn -> %{request_id: req(), id: id, name: "x"} end

    results = at_once(for _ <- 1..2, do: fn -> LinkCreate.run(w.d, "boss", cmd.()) end)
    assert results |> Enum.map(&outcome/1) |> Enum.sort() == [:limit_reached, :ok]
  end

  test "FM60 FM70 no table holds a token and no query log carries it or what was sent", %{w: w} do
    id = published!(w)
    level = Logger.level()
    Logger.configure(level: :debug)
    on_exit(fn -> Logger.configure(level: level) end)

    {token, log} =
      with_log(fn ->
        cmd = %{request_id: "req-link", id: id, name: "Website"}
        {:ok, %{token: token}} = LinkCreate.run(w.d, "boss", cmd)
        {:ok, _} = LinkCreate.run(w.d, "boss", cmd)
        token = token.()
        {:ok, _} = send_by(w, token, %{data: %{"name" => "Zyxanon"}})
        token
      end)

    Logger.configure(level: level)
    assert log =~ "form_submissions"
    refute log =~ token
    refute log =~ "Zyxanon"
    assert holding(token) == []
    assert holding("Zyxanon") == ["form_submissions"]
  end

  test "FM19 no query log carries what was sent", %{w: w} do
    id = published!(w)
    level = Logger.level()
    Logger.configure(level: :debug)
    on_exit(fn -> Logger.configure(level: level) end)

    log =
      ExUnit.CaptureLog.capture_log(fn ->
        sid = sent!(w, id, %{"name" => "Zyxlogged"})
        {:ok, %{submissions: [_]}} = Submissions.run(w.d, "boss", %{id: id})
        {:ok, _} = Mark.run(w.d, "boss", %{request_id: req(), id: sid, mark: :process})
      end)

    Logger.configure(level: level)
    assert log =~ "form_submissions"
    refute log =~ "Zyxlogged"
  end

  test "FM18 after delete, and 30 days after spam, no table of the network holds what was sent",
       %{
         w: w
       } do
    id = published!(w)
    limit!(w, id, 2)

    deleted = sent!(w, id, %{"name" => "Zyxdeleted", "why" => "Zyxdeleted too"})
    spam = sent!(w, id, %{"name" => "Zyxspam"})
    assert holding("Zyxdeleted") == ["form_submissions"]
    assert holding("Zyxspam") == ["form_submissions"]

    mark = &Mark.run(w.d, "boss", %{request_id: req(), id: &1, mark: &2})
    {:ok, _} = mark.(deleted, :process)
    {:ok, _} = mark.(deleted, :delete)
    {:ok, _} = mark.(spam, :spam)
    assert holding("Zyxdeleted") == []

    Clock.advance_days(w.env, 30)
    assert {:ok, %{purged: [^spam]}} = PurgeSpam.run(w.d)
    assert holding("Zyxspam") == []

    %{rows: [[0]]} =
      Repo.query!("SELECT count(*) FROM knowledge.form_submissions WHERE content IS NOT NULL")
  end
end
