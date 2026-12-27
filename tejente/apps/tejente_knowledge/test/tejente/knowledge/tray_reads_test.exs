defmodule Tejente.Knowledge.TrayReadsTest do
  # PF4: the tray, a handoff that is sent and a question like others read what they need, at once. The stores
  # here lack what would read everything (`list/1` of the handoffs) or one by one (`get/2`): using it fails.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Contracts.Helpers, only: [claim: 2, document: 2, gap: 2, work: 2]
  import Tejente.Knowledge.Test.Fixture, except: [claim: 2]

  alias Tejente.Knowledge.Handoffs.Application.Send
  alias Tejente.Knowledge.Pending.Application.{Pending, Query, Sources}
  alias Tejente.Knowledge.Pending.Application.Sources.{Document, Expiring, Handoff, Work}
  alias Tejente.Knowledge.Shared.Application.{Context, SimilarGaps}
  alias Tejente.Knowledge.Test.InMemory

  defmodule SomeHandoffs do
    alias Tejente.Knowledge.Test.InMemory.HandoffStore
    defdelegate list(reader, filter), to: HandoffStore
    defdelegate get_many(reader, ids), to: HandoffStore
    defdelegate save(tx, handoff), to: HandoffStore
  end

  defmodule ManyClaims do
    defdelegate get_many(reader, ids), to: InMemory.ClaimStore
  end

  defmodule ManyDocuments do
    defdelegate get_many(reader, ids), to: InMemory.DocumentStore
  end

  defmodule ManyWorks do
    defdelegate get_many(reader, ids), to: InMemory.WorkStore
  end

  defmodule ManyGaps do
    defdelegate get_many(reader, ids), to: InMemory.GapStore
  end

  @key %{key: "muse", key_id: "k-muse"}
  @all Enum.map(Sources.all(), & &1.permission())

  defp save(w, store, items) do
    w.d.uow.in_area(w.d.scope, "regulations", fn tx ->
      for item <- items, do: :ok = Map.fetch!(w.d, store).save(tx, item)
    end)
  end

  defp some_handoffs(w), do: %{w | d: %{w.d | handoffs: SomeHandoffs}}

  defp send!(w, from, to, text) do
    cmd = %{request_id: req(), to: to, area: "projects", text: text}
    {:ok, result} = Send.run(w.d, from, cmd, @key)
    result
  end

  defp query(w, actor) do
    %Query{
      actor: Context.resolve!(w.d, actor),
      key: %{id: "k-other", name: "claude"},
      areas: ~w(regulations projects building-solutions),
      now: Context.now(w.d),
      permissions: @all
    }
  end

  defp read(source, d, q, ids) do
    source.items(d, q, Enum.map(ids, &%{id: &1, covers: []})) |> Enum.map(& &1.id) |> Enum.sort()
  end

  test "PF4 sending says what the sender has waiting on the same anchor, and nothing of others" do
    w = some_handoffs(setup())
    %{handoff_id: first} = send!(w, "pedro", "ana", "First.")
    send!(w, "marta", "ana", "Of somebody else.")

    assert %{pending_on_same_anchor: [%{handoff_id: ^first, text: "First."}]} =
             send!(w, "pedro", "ana", "Second.")
  end

  test "PF4 the tray holds the handoffs for the member, for their role and the replies, no others" do
    w = some_handoffs(setup())
    %{handoff_id: mine} = send!(w, "pedro", "ana", "For Ana.")
    %{handoff_id: other} = send!(w, "pedro", "marta", "For Marta.")

    handoffs = fn actor ->
      opts = %{key: "claude", key_id: "k-other", permissions: @all}
      {:ok, %{groups: groups}} = Pending.run(w.d, actor, %{}, opts)
      for %{items: items} <- groups, %{type: :handoff, id: id} <- items, do: id
    end

    assert handoffs.("ana") == [mine]
    assert handoffs.("marta") == [other]
    assert handoffs.("luis") == []
    assert Handoff.next_change(w.d, query(w, "ana")) != nil
    assert Handoff.next_change(w.d, query(w, "luis")) == nil
  end

  test "PF4 the items of a page are read again at once" do
    w = setup()
    %{handoff_id: handoff} = send!(w, "pedro", "ana", "For Ana.")
    now = Context.now(w.d)

    save(w, :claims, [
      claim("claim_1", state: :expired, owner: "role:technical-architect"),
      claim("claim_2", valid_until: DateTime.add(now, 900, :day))
    ])

    version = %{number: 1, by: "pedro", key: "muse", key_id: "k-muse", at: now}
    shared = [versions: [version], share_with: [%{to: "luis", until: nil}]]
    save(w, :documents, [document("document_1", shared)])
    assigned = [area: "projects", assignees: [%{id: "luis", at: now, by: "marta"}]]
    save(w, :work, [work("work_1", assigned), work("work_2", [state: :done] ++ assigned)])

    luis = query(w, "luis")
    many = &Map.merge(w.d, &1)

    assert read(Handoff, many.(%{handoffs: SomeHandoffs}), query(w, "ana"), [handoff, "gone"]) ==
             [handoff]

    assert read(Expiring, many.(%{claims: ManyClaims}), luis, ~w(claim_1 claim_2 gone)) ==
             ~w(claim_1)

    assert read(Document, many.(%{documents: ManyDocuments}), luis, ~w(document_1 gone)) ==
             ~w(document_1)

    assert read(Work, many.(%{work: ManyWorks}), luis, ~w(work_1 work_2 gone)) == ~w(work_1)
  end

  test "PF4 the gaps like a question are read at once, the closest first" do
    w = setup()
    question = "Which insulation goes on the ventilated facade?"
    [vector] = Context.embed!(w.d, [question], :query)

    save(w, :gaps, [
      gap("gap_1", question: question, vector: vector, state: :closed),
      gap("gap_2", question: question, vector: vector)
    ])

    w.d.uow.in_area(w.d.scope, "regulations", fn tx ->
      meta = %{area: "regulations", kind: :gap, model: w.d.embedder.model(w.d.scope)}
      for id <- ~w(gap_1 gap_2 gap_gone), do: :ok = w.d.vectors.upsert(tx, id, vector, meta)
    end)

    d = %{w.d | gaps: ManyGaps}
    assert %{id: "gap_2"} = SimilarGaps.find_similar_gap(d, question, vector)
  end
end
