defmodule Tejente.Knowledge.FragmentStoreTest do
  @moduledoc "EV2, EV9 (request 13): the fragments in PostgreSQL, one network apart from another."
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Documents.Domain.{Document, Fragment}
  alias Tejente.Knowledge.Documents.Infrastructure.EctoFragmentStore, as: Store
  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.EctoUnitOfWork, as: Uow
  alias Tejente.Knowledge.Test.Postgres

  @moduletag :postgres

  setup_all do: Postgres.real_connections()

  setup do:
          (
            Postgres.empty!()
            :ok
          )

  defp fragment(document, version, position, text),
    do:
      Fragment.build(
        %Document{id: document, area: "projects", title: "t", depositor: "a"},
        version,
        "sha-#{version}",
        position,
        text
      )

  test "EV2 saves, lists by version and by document, and removes a document's fragments" do
    acme = Scope.new("acme")

    fragments = [
      fragment("document_1", 1, 0, "first"),
      fragment("document_1", 1, 1, "second"),
      fragment("document_1", 2, 0, "first"),
      fragment("document_2", 1, 0, "other")
    ]

    Uow.in_area(acme, "projects", &Store.save_all(&1, fragments))
    # saving again replaces, never duplicates
    Uow.in_area(acme, "projects", &Store.save_all(&1, fragments))

    assert ["first", "second"] =
             acme |> Store.list_version("document_1", 1) |> Enum.map(& &1.text)

    assert [{1, 0}, {1, 1}, {2, 0}] =
             acme |> Store.list_document("document_1") |> Enum.map(&{&1.version, &1.position})

    [one | _] = Store.list_version(acme, "document_1", 1)
    assert %{area: "projects", version_sha256: "sha-1", text_hash: hash} = one
    assert hash == Fragment.text_hash("first")

    removed = Uow.in_area(acme, "projects", &Store.delete_document(&1, "document_1"))
    assert length(removed) == 3
    assert Store.list_document(acme, "document_1") == []
    assert [_] = Store.list_document(acme, "document_2")
  end

  test "EV9 another network never sees them" do
    Uow.in_area(
      Scope.new("acme"),
      "projects",
      &Store.save_all(&1, [fragment("document_1", 1, 0, "secret")])
    )

    assert Store.list_document(Scope.new("globex"), "document_1") == []
  end

  test "EV5 links a claim to its fragments and reads them both ways; removing the document drops the links" do
    acme = Scope.new("acme")
    [one, two] = [fragment("document_1", 1, 0, "first"), fragment("document_1", 1, 1, "second")]

    Uow.in_area(acme, "projects", fn tx ->
      Store.save_all(tx, [one, two])
      Store.link(tx, "claim_1", one.id)
      Store.link(tx, "claim_1", one.id)
      Store.link(tx, "claim_2", one.id)
    end)

    assert [^one] = Store.linked(acme, "claim_1")
    assert %{} = by_fragment = Store.claims_of(acme, [one.id, two.id])
    assert by_fragment == %{one.id => ["claim_1", "claim_2"]}
    assert [^two] = Store.get_many(acme, [two.id, "missing"])
    assert Store.linked(Scope.new("globex"), "claim_1") == []

    Uow.in_area(acme, "projects", &Store.delete_document(&1, "document_1"))
    assert Store.linked(acme, "claim_1") == []
    assert Store.claims_of(acme, [one.id]) == %{}
  end

  test "EV6 finds the fragments of a text by vector id, newest version first" do
    acme = Scope.new("acme")
    old = fragment("document_1", 1, 0, "same text")
    new = fragment("document_1", 2, 0, "same text")
    other = fragment("document_1", 2, 1, "another")
    Uow.in_area(acme, "projects", &Store.save_all(&1, [old, new, other]))

    assert [^new, ^old] = Store.by_vector_ids(acme, [new.vector_id])
    assert Store.by_vector_ids(acme, []) == []
    assert Store.by_vector_ids(Scope.new("globex"), [new.vector_id]) == []
  end
end
