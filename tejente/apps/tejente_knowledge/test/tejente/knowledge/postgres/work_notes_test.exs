defmodule Tejente.Knowledge.Postgres.WorkNotesTest do
  # WK24, WK26, WK27 (SPRINT-138) on PostgreSQL, with real connections: two writers at once, what is left of a
  # removed note, and what one network reads of another.
  use ExUnit.Case, async: false

  import Tejente.Knowledge.Test.Fixture, only: [req: 0]

  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.{Repo, TenantGuard}
  alias Tejente.Knowledge.Test.Postgres
  alias Tejente.Knowledge.Work.Application.{AddNote, Close, Create, Get, RemoveNote}

  @moduletag :postgres

  setup_all do: Postgres.real_connections()

  setup do
    d = Postgres.world().d

    {:ok, %{work_id: id}} =
      Create.run(d, "pedro", %{
        request_id: req(),
        area: "projects",
        title: "Tarea",
        description: "Lo pedido.",
        acceptance: "Hecho así.",
        assignees: ["ana"]
      })

    %{d: d, id: id}
  end

  defp note(d, actor, id, text, request \\ nil),
    do: AddNote.run(d, actor, %{request_id: request || req(), id: id, note: text})

  defp get(d, id), do: Get.run(d, "pedro", %{id: id, limit: 100})

  defp at_once(funs) do
    funs
    |> Enum.map(fn fun ->
      Task.async(fn ->
        receive do: (:go -> fun.())
      end)
    end)
    |> tap(fn tasks -> Enum.each(tasks, &send(&1.pid, :go)) end)
    |> Task.await_many()
  end

  test "WK24 notes written by transactions at once are all kept and the work does not change",
       ctx do
    {:ok, before} = get(ctx.d, ctx.id)

    results =
      at_once(
        for n <- 1..8,
            do: fn -> note(ctx.d, Enum.at(~w(ana pedro), rem(n, 2)), ctx.id, "n#{n}") end
      )

    assert Enum.all?(results, &match?({:ok, _}, &1))
    {:ok, after_} = get(ctx.d, ctx.id)
    assert after_.notes_total == 8
    assert after_.notes |> Enum.map(& &1.text) |> Enum.sort() == Enum.map(1..8, &"n#{&1}")

    assert Map.drop(after_, [:notes, :notes_total]) == Map.drop(before, [:notes, :notes_total])
  end

  test "WK24 a note at once with the closing is kept before it or refused", ctx do
    [noted, closed] =
      at_once([
        fn -> note(ctx.d, "pedro", ctx.id, "A la vez") end,
        fn ->
          Close.run(ctx.d, "ana", %{
            request_id: req(),
            id: ctx.id,
            outcome: :done,
            reason: "Hecho"
          })
        end
      ])

    assert {:ok, _} = closed
    {:ok, work} = get(ctx.d, ctx.id)
    assert work.state == :done

    case noted do
      {:ok, _} -> assert work.notes_total == 1
      {:error, %{code: :invalid_transition}} -> assert work.notes_total == 0
    end
  end

  test "WK26 after removing a note its text is in no table of the network", ctx do
    secret = "Palabra-que-no-debe-quedar"
    request = req()
    {:ok, %{note_id: note_id}} = note(ctx.d, "ana", ctx.id, secret, request)
    {:ok, _} = note(ctx.d, "ana", ctx.id, secret <> " bis", req())
    assert "work_notes" in holding(secret)

    cmd = %{request_id: req(), id: ctx.id, note_id: note_id}
    assert {:ok, _} = RemoveNote.run(ctx.d, "ana", cmd)
    {:ok, %{notes: [%{id: other} | _]}} = get(ctx.d, ctx.id)
    assert {:ok, _} = RemoveNote.run(ctx.d, "ana", %{cmd | request_id: req(), note_id: other})

    assert holding(secret) == []
    assert {:ok, %{notes: [_, gone]}} = get(ctx.d, ctx.id)
    assert %{author: "ana", removed_by: "ana", at: %DateTime{}, removed_at: %DateTime{}} = gone
  end

  test "WK27 another network neither reads the notes nor removes them", ctx do
    {:ok, %{note_id: note_id}} = note(ctx.d, "ana", ctx.id, "De acme")
    assert ctx.d.work_notes.page(Scope.new("globex"), ctx.id, nil, 10) == []

    # row level security, whatever the SQL says
    {:ok, rows} =
      Repo.transaction(fn ->
        Repo.query!(
          "SELECT set_config('app.network_id', 'globex', true), set_config('role', 'tejente_app', true)"
        )

        rows = Repo.query!("SELECT id FROM knowledge.work_notes").rows
        updated = Repo.query!("UPDATE knowledge.work_notes SET text = 'x'").num_rows
        Repo.query!("SELECT set_config('role', 'none', true)")
        {rows, updated}
      end)

    assert rows == {[], 0}
    assert {:ok, %{notes: [%{id: ^note_id, text: "De acme"}]}} = get(ctx.d, ctx.id)
  end

  # `data` as `EctoWorkStore` wrote it before there were notes (SPRINT-138)
  @before """
  {"$s":"Elixir.Tejente.Knowledge.Work.Domain.Work","f":{"acceptance":null,"area":"projects",
  "assignees":[{"$am":{"at":{"$dt":"2026-12-20T10:00:00Z"},"by":"pedro","id":"ana"}}],"author":"pedro",
  "claim":null,"closed_at":null,"created_at":{"$dt":"2026-12-20T10:00:00Z"},"description":"Lo pedido.",
  "due_at":null,"history":[{"$am":{"at":{"$dt":"2026-12-20T10:00:00Z"},"by":"pedro","detail":{"$am":
  {"priority":{"$a":"normal"}}},"kind":{"$a":"created"},"reason":null}}],"id":"work_before",
  "lease_minutes":60,"links":[],"overdue_notified_at":null,"priority":{"$a":"normal"},"result":null,
  "state":{"$a":"open"},"title":"Antes","updated_at":{"$dt":"2026-12-20T10:00:00Z"}}}
  """

  test "WK27 a work stored before this sprint loads with no notes and takes one", ctx do
    Repo.query!(
      "INSERT INTO knowledge.work_items (network_id, id, area, state, data) " <>
        "VALUES ('acme', 'work_before', 'projects', 'open', $1::text::jsonb)",
      [@before]
    )

    assert {:ok, %{title: "Antes", description: "Lo pedido.", notes: [], notes_total: 0}} =
             get(ctx.d, "work_before")

    assert {:ok, _} = note(ctx.d, "ana", "work_before", "La primera")
    assert {:ok, %{notes_total: 1}} = get(ctx.d, "work_before")
  end

  test "WK25 a forged cursor past what the column holds is refused", ctx do
    forged =
      Tejente.Knowledge.Shared.Application.Page.encode(:work_notes, {ctx.id, 10_000_000_000})

    assert {:error, %{code: :invalid_cursor}} =
             Get.run(ctx.d, "pedro", %{id: ctx.id, cursor: forged})
  end

  # the tables of the network with `text` anywhere in a row
  defp holding(text) do
    for table <- TenantGuard.tables(),
        %{rows: [[count]]} =
          Repo.query!(
            "SELECT count(*) FROM knowledge.#{table} t WHERE network_id = 'acme' AND t::text LIKE $1",
            ["%#{text}%"]
          ),
        count > 0,
        do: table
  end
end
