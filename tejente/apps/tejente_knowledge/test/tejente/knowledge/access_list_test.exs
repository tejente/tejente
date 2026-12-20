defmodule Tejente.Knowledge.AccessListTest do
  # AR2 and PG1, PG2 (SPRINT-070): the pages of the access requests.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.AccessRequests.Application.List
  alias Tejente.Knowledge.AccessRequests.Domain.AccessRequest
  alias Tejente.Knowledge.Shared.Domain.Tx
  alias Tejente.Knowledge.Test.InMemory.Clock

  defp request!(w, n) do
    {:ok, request} =
      AccessRequest.new(
        %{id: "areq_#{n}", area: "projects", requester: "pedro", reason: "To prepare an offer."},
        Clock.now(w.d.scope)
      )

    :ok = w.d.access_requests.save_request(struct(Tx, Map.from_struct(w.d.scope)), request)
    request.id
  end

  test "PG1 PG2 access list takes up to 100, 20 by default, and walks them all" do
    w = setup()
    ids = for n <- 1..101, do: request!(w, n)

    assert {:ok, %{requests: page}} = List.run(w.d, "pedro")
    assert length(page) == 20

    assert {:ok, %{total: 101, requests: first, next_cursor: cursor}} =
             List.run(w.d, "pedro", %{limit: 100})

    assert length(first) == 100

    assert {:ok, %{requests: rest} = last} =
             List.run(w.d, "pedro", %{limit: 100, cursor: cursor})

    refute Map.has_key?(last, :next_cursor)
    assert Enum.sort(Enum.map(first ++ rest, & &1.id)) == Enum.sort(ids)

    for bad <- [0, 101] do
      assert {:error, %{code: :invalid_input, message: "limit must be between 1 and 100"}} =
               List.run(w.d, "pedro", %{limit: bad})
    end
  end
end
