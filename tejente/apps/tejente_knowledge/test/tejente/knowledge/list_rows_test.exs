defmodule Tejente.Knowledge.ListRowsTest do
  # PF34-PF36 (SPRINT-163): who sees a row is who sees what it is the row of, and a page loads only itself.
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Tejente.Knowledge.Documents.Application.{ListDocuments, PendingDocuments}
  alias Tejente.Knowledge.Documents.Domain.{Document, DocumentRow}
  alias Tejente.Knowledge.Search.Application.Search
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.ListsWorld, as: World
  alias Tejente.Knowledge.Work.Application.Create, as: CreateWork

  @now World.now()
  @names ~w(marta pedro ana role:partner role:site-manager)

  defp instant do
    one_of([
      constant(nil),
      map(
        member_of([-86_400_000_000, -1, 0, 1, 86_400_000_000]),
        &DateTime.add(@now, &1, :microsecond)
      )
    ])
  end

  defp share,
    do: fixed_map(%{to: member_of(@names), until: instant(), outside?: boolean()})

  defp version do
    fixed_map(%{
      number: member_of([1, 2]),
      sha256: constant("s"),
      name: constant("a.pdf"),
      media_type: constant("application/pdf"),
      by: member_of(~w(marta pedro ana)),
      key: member_of(~w(web laptop)),
      at: constant(@now)
    })
  end

  defp download do
    fixed_map(%{
      actor: member_of(~w(marta pedro ana)),
      version: member_of([1, 2]),
      key: member_of(~w(web laptop)),
      at: constant(@now)
    })
  end

  defp document do
    gen all(
          depositor <- member_of(~w(marta pedro ana)),
          status <- member_of([:active, :retired]),
          restricted <- boolean(),
          shares <- list_of(share(), max_length: 3),
          versions <- list_of(version(), min_length: 1, max_length: 2),
          downloads <- list_of(download(), max_length: 3)
        ) do
      %Document{
        id: "doc_1",
        area: "open",
        title: "t",
        depositor: depositor,
        status: status,
        restricted: restricted,
        share_with: shares,
        versions: versions,
        downloads: downloads
      }
    end
  end

  defp viewer do
    fixed_map(%{
      id: member_of(~w(marta pedro ana)),
      roles: list_of(member_of(["role:partner", "role:site-manager"]), max_length: 2),
      sees_area?: boolean(),
      owner?: boolean(),
      now: constant(@now)
    })
  end

  property "PF34 the rules of documents say of a row what they say of the document" do
    check all(document <- document(), viewer <- viewer(), max_runs: 500) do
      row = DocumentRow.of(document, %{downloads: true})
      key = %{name: "web", id: "web"}

      assert Document.visible?(row, viewer) == Document.visible?(document, viewer)
      assert Document.addressed_to?(row, viewer) == Document.addressed_to?(document, viewer)
      assert Document.pending?(row, viewer, key) == Document.pending?(document, viewer, key)
      assert Document.next_share_end(row, @now) == Document.next_share_end(document, @now)
    end
  end

  test "PF37 a question with no significant word gives the title of the work of a claim found" do
    w = Fixture.setup()
    claim = Fixture.active_claim(w, area: "projects", text: "El ERP va los lunes.")

    {:ok, %{work_id: work}} =
      CreateWork.run(w.d, "marta", %{
        request_id: "work-erp",
        area: "projects",
        title: "Call the supplier",
        links: [%{type: :claim, id: claim}]
      })

    {:ok, result} = Search.run(w.d, "marta", %{question: "El ERP va"}, %{related: true})

    assert [%{id: ^work, title: "Call the supplier"}] = result.related.works
  end

  test "PF35 the documents waiting are as many as the list of the unread for every member and key" do
    w = World.build(Fixture.setup(areas: World.areas(), actors: World.actors(), now: @now))

    for member <- World.members(), key <- [%{key: "web"}, %{key: "laptop", key_id: "k1"}] do
      {:ok, %{pending: pending}} = PendingDocuments.run(w.d, member, %{}, key)

      {:ok, %{total: total}} =
        ListDocuments.run(w.d, member, %{unread: true, with_total: true}, key)

      assert pending == total, "#{member} #{key.key}"
    end
  end
end

defmodule Tejente.Knowledge.ListRowsPostgresTest do
  # PF35, PF36 (SPRINT-163): a page of 20 of a hundred more decodes at most 20 whole objects of its list.
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Cases.Application.Search, as: CaseSearch
  alias Tejente.Knowledge.Documents.Application.{ListDocuments, PendingDocuments}
  alias Tejente.Knowledge.Pointers.Application.Search, as: PointerSearch
  alias Tejente.Knowledge.Test.Contracts.Helpers
  alias Tejente.Knowledge.Test.ListsWorld, as: World
  alias Tejente.Knowledge.Test.{Postgres, QueryCount}
  alias Tejente.Knowledge.Work.Application.Search, as: WorkSearch

  setup_all do: Postgres.real_connections()

  setup do
    w = Postgres.world(areas: World.areas(), actors: World.actors(), now: World.now())
    w = World.build(w)

    Helpers.write(%{d: w.d}, fn tx ->
      for n <- 101..220 do
        :ok = w.d.work.save(tx, Helpers.work("work_#{n}", area: "open"))

        :ok =
          w.d.documents.save(
            tx,
            Helpers.document("doc_#{n}",
              area: "open",
              versions: [
                %{
                  number: 1,
                  sha256: "s",
                  name: "a",
                  media_type: "text/plain",
                  by: "ana",
                  key: "web",
                  at: World.now(),
                  size: 1,
                  link: false
                }
              ]
            )
          )

        [c | _] = w.d.cases.list(tx, %{limit: 1})
        :ok = w.d.cases.save(tx, %{c | id: "case_#{n}", area: "open", state: :open})
        [p | _] = w.d.pointers.list(tx, %{})

        :ok =
          w.d.pointers.save(tx, %{
            p
            | id: "pointer_#{n}",
              area: "open",
              state: :active,
              destination: "entity_01"
          })
      end

      entity = w.d.entities.get(tx, "entity_01")
      :ok = w.d.entities.save(tx, %{entity | area: "open"})
    end)

    %{w: w}
  end

  # The rows a statement gave back, and those it decoded as whole objects of `table`.
  defp statements(fun) do
    rows_read = fn meta ->
      case meta[:result] do
        {:ok, %{num_rows: n}} -> %{num_rows: n}
        _ -> %{}
      end
    end

    {result, statements} = QueryCount.count(fun, annotate: rows_read)
    {result, QueryCount.reads(statements)}
  end

  defp whole(statements, table),
    do:
      for(
        s <- statements,
        s.sql =~ ~r/SELECT data\b[^(]*FROM knowledge\.#{table}\b/,
        do: s.num_rows
      )

  test "PF36 a page of 20 loads at most 20 whole objects of its list", %{w: w} do
    lists = [
      {"documents", :documents, fn -> ListDocuments.run(w.d, "marta", %{}) end},
      {"documents", :documents, fn -> ListDocuments.run(w.d, "marta", %{sort: :title}) end},
      {"work_items", :works, fn -> WorkSearch.run(w.d, "marta", %{}) end},
      {"work_items", :works, fn -> WorkSearch.run(w.d, "marta", %{waiting: false}) end},
      {"cases", :cases, fn -> CaseSearch.run(w.d, "marta", %{}) end},
      {"pointers", :pointers, fn -> PointerSearch.run(w.d, "marta", %{}) end}
    ]

    for {table, field, list} <- lists do
      {{:ok, result}, statements} = statements(list)
      assert length(result[field]) == 20

      assert Enum.sum(whole(statements, table)) == 20,
             "#{table}: #{inspect(whole(statements, table))}"
    end
  end

  test "PF36 the works and cases of a page load at most 20 whole works and cases", %{w: w} do
    for list <- [
          fn -> WorkSearch.run(w.d, "marta", %{}) end,
          fn -> CaseSearch.run(w.d, "marta", %{}) end
        ] do
      {{:ok, _}, statements} = statements(list)

      of_works =
        for s <- statements,
            s.sql =~ ~r/^\s*SELECT data, case_id.*FROM knowledge\.work_items/s,
            do: s.num_rows

      # the works of the page, or those its cases stand on; never one read for each
      assert length(of_works) == 1 and Enum.sum(of_works) <= 20
    end
  end

  test "PF35 the counter of documents waiting loads no whole document", %{w: w} do
    {{:ok, %{pending: pending}}, statements} =
      statements(fn -> PendingDocuments.run(w.d, "pedro", %{}) end)

    assert pending > 0
    assert whole(statements, "documents") == []
    assert [rows] = Enum.filter(statements, &(&1.sql =~ "knowledge.documents"))
    assert rows.sql =~ "jsonb_to_record"
  end
end
