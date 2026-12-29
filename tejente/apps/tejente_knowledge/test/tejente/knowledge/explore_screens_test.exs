defmodule Tejente.Knowledge.ExploreScreensTest do
  # VF2, VF3: what Explorar and «Todas las fichas» read.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Disputes.Application.Dispute
  alias Tejente.Knowledge.Documents.Application.{Deposit, ListDocuments}
  alias Tejente.Knowledge.Search.Application.{GetClaim, ListClaims, Search}
  alias Tejente.Knowledge.Test.InMemory.Clock
  alias Tejente.Knowledge.Work.Application.Create

  @area "projects"
  @standing [:active, :suspect, :disputed, :expired]

  defp list(w, cmd) do
    {:ok, result} = ListClaims.run(w.d, "marta", Map.put_new(cmd, :states, @standing))
    result
  end

  defp texts(result), do: Enum.map(result.claims, & &1.text)

  defp claim!(w, text, fields \\ []),
    do: active_claim(w, Keyword.merge([area: @area, text: text], fields))

  defp until(w, id, days) do
    until = DateTime.add(w.d.clock.now(w.d.scope), days * 86_400, :second)
    w.d.claims.save(tx(w.d), %{claim(w, id) | valid_until: until})
  end

  test "VF3 filters by author and by expiry" do
    w = setup()
    soon = claim!(w, "Scaffolds are inspected weekly.")
    later = claim!(w, "Anchors are stainless steel.")
    claim!(w, "The site opens early.")
    until(w, soon, 10)
    until(w, later, 60)

    assert texts(list(w, %{expiry: :in_30d})) == ["Scaffolds are inspected weekly."]
    assert list(w, %{expiry: :in_90d}).total == 2
    assert texts(list(w, %{expiry: :none})) == ["The site opens early."]
    assert list(w, %{expiry: :expired}).total == 0

    Clock.advance_days(w.env, 11)
    assert texts(list(w, %{expiry: :expired})) == ["Scaffolds are inspected weekly."]

    assert list(w, %{author: "marta"}).total == 3
    assert list(w, %{author: "pedro"}).total == 0
  end

  test "VF3 keywords reach the source only when asked, so agents see no change" do
    w = setup()
    claim!(w, "Anchors are stainless steel.")

    assert list(w, %{keywords: ["minutes"]}).total == 0
    assert list(w, %{keywords: ["minutes"], search_source: true}).total == 1
  end

  test "VF3 sorts by recent change, expiry, use and text, paging without repeats" do
    w = setup()
    b = claim!(w, "Bravo rule about wool.")
    Clock.advance_days(w.env, 1)
    a = claim!(w, "Alpha rule about steel.")
    Clock.advance_days(w.env, 1)
    c = claim!(w, "Charlie rule about membranes.")
    until(w, c, 5)
    until(w, b, 50)

    {:ok, _} = Search.run(w.d, "pedro", %{question: "Bravo rule about wool."})

    order = fn sort -> Enum.map(list(w, %{sort: sort}).claims, & &1.id) end

    assert order.(:recent) == [c, a, b]
    assert order.(:expiry) == [c, b, a]
    assert order.(:text) == [a, b, c]
    assert hd(order.(:used)) == b

    first = list(w, %{sort: :text, limit: 2})
    second = list(w, %{sort: :text, limit: 2, cursor: first.next_cursor})
    assert Enum.map(first.claims ++ second.claims, & &1.id) == [a, b, c]
    assert second.next_cursor == nil
    assert first.total == 3

    assert {:error, %{code: :invalid_cursor}} =
             ListClaims.run(w.d, "marta", %{sort: :text, cursor: "nope"})
  end

  test "VF3 each claim can say how many questions it answered" do
    w = setup()
    claim!(w, "Bravo rule about wool.")
    {:ok, _} = Search.run(w.d, "pedro", %{question: "Bravo rule about wool."})

    assert [%{answered: 1}] = list(w, %{with_usage: true}).claims
    assert [plain] = list(w, %{}).claims
    refute Map.has_key?(plain, :answered)
  end

  test "VF2 a question can also answer related documents and work, only when asked" do
    w = setup()
    claim = claim!(w, "Scaffolds are inspected weekly.")

    {:ok, _} =
      Deposit.run(
        w.d,
        "marta",
        %{request_id: req(), area: @area, title: "Scaffold inspection form", text: "# Form"},
        %{key: "muse"}
      )

    {:ok, _} =
      Create.run(w.d, "marta", %{
        request_id: req(),
        area: @area,
        title: "Renew the yearly check",
        links: [%{type: :claim, id: claim}]
      })

    question = %{question: "Are scaffolds inspected weekly?"}
    {:ok, plain} = Search.run(w.d, "marta", question)
    refute Map.has_key?(plain, :related)

    {:ok, %{related: related}} = Search.run(w.d, "marta", question, %{related: true})
    assert [%{title: "Scaffold inspection form"}] = related.documents
    assert [%{title: "Renew the yearly check"}] = related.works
  end

  test "CU37 the related documents of a question are not matched by their description" do
    w = setup()
    claim!(w, "Scaffolds are inspected weekly.")

    {:ok, _} =
      Deposit.run(
        w.d,
        "marta",
        %{
          request_id: req(),
          area: @area,
          title: "Yard form",
          description: "Scaffolds inspected weekly",
          text: "# Form"
        },
        %{key: "muse"}
      )

    question = %{question: "Are scaffolds inspected weekly?"}
    {:ok, %{related: related}} = Search.run(w.d, "marta", question, %{related: true})
    assert related.documents == []
  end

  test "VF2 documents can be found by the words of their title or tags" do
    w = setup()

    {:ok, _} =
      Deposit.run(
        w.d,
        "marta",
        %{request_id: req(), area: @area, title: "Póliza de la nave", text: "# x"},
        %{key: "muse"}
      )

    found = fn cmd ->
      {:ok, %{documents: docs}} = ListDocuments.run(w.d, "marta", cmd, %{key: "web"})
      length(docs)
    end

    assert found.(%{keywords: ["poliza", "nave"]}) == 1
    assert found.(%{keywords: ["poliza", "tejado"]}) == 0
    assert found.(%{keywords: ["poliza", "tejado"], match: :any}) == 1
  end

  test "VF1 a suspect claim says which claim it doubts, not its id" do
    w = setup()
    base = claim!(w, "Base rule.")
    top = claim!(w, "Top rule.")
    :ok = w.d.graph.add(tx(w.d), %{from: top, to: base, type: :depends_on})

    {:ok, _} =
      Dispute.run(w.d, "pedro", %{request_id: req(), id: base, type: :doubtful, reason: "Old."})

    {:ok, view} = GetClaim.run(w.d, "marta", %{id: top})
    assert [%{origin: :dispute, text: "Base rule."}] = view.causes

    {:ok, disputed} = GetClaim.run(w.d, "marta", %{id: base})
    assert disputed.dispute_reason == "Old."
  end
end
