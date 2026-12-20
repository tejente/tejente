defmodule Tejente.Knowledge.ListDocumentsTest do
  # FD1..FD3, FD5 (redesign F4): the list of documents with total, types, scopes, sorts and a cursor
  # per sort. Without the new fields the answer is the one agents have always had.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Documents.Application.{Deposit, GetDocument, ListDocuments}
  alias Tejente.Knowledge.Test.InMemory.Clock

  defp deposit(w, actor, fields, opts \\ %{key: "web"}) do
    fields = Map.new(fields)
    base = %{request_id: req(), area: "projects", title: "Plan"}
    body = if Map.has_key?(fields, :file), do: %{}, else: %{text: "# Plan"}
    cmd = base |> Map.merge(body) |> Map.merge(fields)

    {:ok, %{document_id: id}} = Deposit.run(w.d, actor, cmd, opts)
    id
  end

  defp file(name, type, content),
    do: %{content: content, name: name, media_type: type}

  defp list(w, actor, cmd, opts \\ %{key: "web"}) do
    {:ok, result} = ListDocuments.run(w.d, actor, cmd, opts)
    result
  end

  defp titles(result), do: Enum.map(result.documents, & &1.title)

  # Three documents, one day apart, oldest first: Árbol, Zeta, Balance.
  defp three(w) do
    deposit(w, "pedro", title: "Árbol", file: file("arbol.pdf", "application/pdf", "a"))
    Clock.advance_days(w.env, 1)
    deposit(w, "pedro", title: "Zeta", file: file("zeta.xlsx", "application/vnd.xlsx", "z"))
    Clock.advance_days(w.env, 1)
    deposit(w, "pedro", title: "Balance", file: file("balance.pdf", "application/pdf", "b"))
  end

  test "PG1 PG2 the list takes up to 100, 20 by default, and walks them all with their total" do
    w = setup()
    ids = for n <- 1..101, do: deposit(w, "pedro", title: "Plan #{n}", text: "# Plan #{n}")

    assert length(list(w, "pedro", %{}).documents) == 20

    first = list(w, "pedro", %{limit: 100, with_total: true})
    assert %{total: 101, next_cursor: cursor} = first
    assert length(first.documents) == 100
    rest = list(w, "pedro", %{limit: 100, with_total: true, cursor: cursor})
    refute Map.has_key?(rest, :next_cursor)

    seen = Enum.map(first.documents ++ rest.documents, & &1.document_id)
    assert Enum.sort(seen) == Enum.sort(ids)

    for bad <- [0, 101] do
      assert {:error, %{code: :invalid_input, message: "limit must be between 1 and 100"}} =
               ListDocuments.run(w.d, "pedro", %{limit: bad}, %{key: "web"})
    end
  end

  test "FD5 without the new fields the answer is the one of today: newest first, an id as cursor, no extras" do
    w = setup()
    three(w)

    result = list(w, "marta", %{limit: 2})

    assert titles(result) == ["Balance", "Zeta"]
    assert is_binary(result.next_cursor)
    refute Map.has_key?(result, :total)
    refute Map.has_key?(result, :media_types)

    assert %{documents: [%{title: "Árbol"}]} =
             list(w, "marta", %{limit: 2, cursor: result.next_cursor})
  end

  test "FD1 with_total counts every document the actor may see, not the page, and none that is hidden" do
    w = setup()
    three(w)
    deposit(w, "pedro", title: "Secreto", share_with: ["ana"])

    assert %{total: 3} = list(w, "luis", %{limit: 1, with_total: true})
    assert %{total: 4} = list(w, "marta", %{limit: 1, with_total: true})
    assert %{total: 4} = list(w, "pedro", %{with_total: true})
    assert %{total: 1} = list(w, "marta", %{with_total: true, keywords: ["balance"]})
  end

  test "FD1 pages of a sort neither repeat nor skip, even if a document arrives between two pages" do
    w = setup()
    three(w)

    first = list(w, "marta", %{sort: :recent, limit: 2})
    assert titles(first) == ["Balance", "Zeta"]

    Clock.advance_days(w.env, 1)
    deposit(w, "pedro", title: "Nuevo", text: "later")

    second = list(w, "marta", %{sort: :recent, limit: 2, cursor: first.next_cursor})
    assert titles(second) == ["Árbol"]
    assert Map.get(second, :next_cursor) == nil
  end

  test "FD2 media_type keeps the documents of that type, and with_types counts the types the actor sees" do
    w = setup()
    three(w)

    deposit(w, "pedro",
      title: "Reservado",
      share_with: ["ana"],
      file: file("r.docx", "text/x-r", "r")
    )

    pdf = list(w, "marta", %{media_type: "application/pdf", with_total: true})
    assert titles(pdf) == ["Balance", "Árbol"]
    assert pdf.total == 2

    # the types are those before the type filter, and only of what the actor may see
    assert %{media_types: types} =
             list(w, "marta", %{media_type: "application/pdf", with_types: true})

    assert Map.new(types, &{&1.media_type, &1.count}) ==
             %{"application/pdf" => 2, "application/vnd.xlsx" => 1, "text/x-r" => 1}

    assert %{media_types: seen} = list(w, "luis", %{with_types: true})
    refute Enum.any?(seen, &(&1.media_type == "text/x-r"))
  end

  test "FD2 unread keeps what is addressed to the actor and not yet downloaded" do
    w = setup()
    mine = deposit(w, "pedro", title: "Para Ana", share_with: ["ana"])
    deposit(w, "pedro", title: "Para nadie")

    assert %{documents: [%{document_id: ^mine}]} = list(w, "ana", %{unread: true})

    {:ok, _} = GetDocument.run(w.d, "ana", %{document_id: mine}, %{key: "web"})
    assert %{documents: []} = list(w, "ana", %{unread: true})
  end

  test "FD2 by_my_agents keeps what the actor deposited through an agent key, not from the web" do
    w = setup()
    agent = deposit(w, "pedro", [title: "Por el agente", text: "a"], %{key: "muse"})
    _web = deposit(w, "pedro", title: "Por la web", text: "b")
    _other = deposit(w, "marta", [title: "De Marta", text: "c"], %{key: "muse"})

    assert [%{document_id: ^agent}] = list(w, "pedro", %{by_my_agents: true}).documents
    assert ["De Marta"] == titles(list(w, "marta", %{by_my_agents: true}))
  end

  test "FD3 title sorts without caring for case or accents, with its own cursor" do
    w = setup()
    three(w)

    result = list(w, "marta", %{sort: :title, limit: 2})
    assert titles(result) == ["Árbol", "Balance"]

    assert titles(list(w, "marta", %{sort: :title, limit: 2, cursor: result.next_cursor})) == [
             "Zeta"
           ]
  end

  test "FD3 retention sorts the soonest end date first and those without a date last" do
    w = setup()
    deposit(w, "pedro", title: "Sin fecha", text: "1")
    deposit(w, "pedro", title: "Tarde", text: "2", retain_until: ~U[2030-01-01 00:00:00Z])
    deposit(w, "pedro", title: "Pronto", text: "3", retain_until: ~U[2027-01-01 00:00:00Z])

    result = list(w, "marta", %{sort: :retention, limit: 2})
    assert titles(result) == ["Pronto", "Tarde"]

    assert titles(list(w, "marta", %{sort: :retention, cursor: result.next_cursor})) == [
             "Sin fecha"
           ]
  end

  test "FD3 a cursor of another order, a garbage cursor and an unknown sort are refused" do
    w = setup()
    three(w)
    %{next_cursor: cursor} = list(w, "marta", %{sort: :title, limit: 1})

    assert {:error, %{code: :invalid_cursor}} =
             ListDocuments.run(w.d, "marta", %{sort: :recent, cursor: cursor}, %{key: "web"})

    assert {:error, %{code: :invalid_cursor}} =
             ListDocuments.run(w.d, "marta", %{sort: :title, cursor: "garbage"}, %{key: "web"})

    assert {:error, %{code: :invalid_input}} =
             ListDocuments.run(w.d, "marta", %{sort: :whenever}, %{key: "web"})
  end
end
