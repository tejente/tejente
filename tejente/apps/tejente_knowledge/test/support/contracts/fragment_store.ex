defmodule Tejente.Knowledge.Test.Contracts.FragmentStoreContract do
  @moduledoc false

  defmacro __using__(_opts) do
    [
      quote location: :keep do
        import Tejente.Knowledge.Test.Contracts.Helpers

        describe "FragmentStore" do
          test "CT5 lists the fragments of a document by version and position, or of one version" do
            a = adapters()
            s = a.d.scope

            write(a, fn tx ->
              :ok =
                a.d.fragments.save_all(tx, [
                  fragment("d1", 10, 0),
                  fragment("d1", 2, 10),
                  fragment("d2", 1, 0),
                  fragment("d1", 2, 2)
                ])

              :ok = a.d.fragments.save_all(tx, [])
            end)

            assert a.d.fragments.list_document(s, "d1") == [
                     fragment("d1", 2, 2),
                     fragment("d1", 2, 10),
                     fragment("d1", 10, 0)
                   ]

            assert a.d.fragments.list_version(s, "d1", 2) |> ids() == ~w(d1:v2:2 d1:v2:10)
            assert a.d.fragments.list_version(s, "d1", 3) == []
            assert a.d.fragments.list_document(s, "nope") == []
          end

          test "CT5 replaces a fragment saved again" do
            a = adapters()
            s = a.d.scope
            write(a, &(:ok = a.d.fragments.save_all(&1, [fragment("d1", 1, 0)])))

            changed =
              fragment("d1", 1, 0,
                area: "projects",
                text: "New text",
                text_hash: "new",
                version_sha256: "other",
                vector_id: "vec-new"
              )

            write(a, &(:ok = a.d.fragments.save_all(&1, [changed])))

            assert a.d.fragments.list_document(s, "d1") == [changed]
          end

          test "EV11 keeps the page of a fragment, nil without one, and replaces it on a new save" do
            a = adapters()
            s = a.d.scope

            write(a, fn tx ->
              :ok =
                a.d.fragments.save_all(tx, [
                  fragment("d1", 1, 0, page: 12),
                  fragment("d1", 1, 1, page: 3),
                  fragment("d1", 1, 2)
                ])
            end)

            assert a.d.fragments.list_document(s, "d1") |> Enum.map(& &1.page) == [12, 3, nil]

            write(a, fn tx ->
              :ok =
                a.d.fragments.save_all(tx, [
                  fragment("d1", 1, 0),
                  fragment("d1", 1, 2, page: 7)
                ])
            end)

            assert a.d.fragments.list_document(s, "d1") |> Enum.map(& &1.page) == [nil, 3, 7]
          end

          test "CT5 gets fragments by id and by vector id, each once and in order, leaving out the unknown" do
            a = adapters()
            s = a.d.scope

            write(a, fn tx ->
              :ok =
                a.d.fragments.save_all(tx, [
                  fragment("d2", 1, 0, vector_id: "vec-a"),
                  fragment("d1", 10, 0, vector_id: "vec-a"),
                  fragment("d1", 2, 10, vector_id: "vec-b"),
                  fragment("d1", 2, 2, vector_id: "vec-a"),
                  fragment("d3", 1, 0, vector_id: "vec-other")
                ])
            end)

            asked = ["d2:v1:0", "nope", "d1:v10:0", "d1:v2:10", "d2:v1:0", "d1:v2:2"]

            assert a.d.fragments.get_many(s, asked) |> ids() ==
                     ~w(d1:v2:2 d1:v2:10 d1:v10:0 d2:v1:0)

            assert a.d.fragments.get_many(s, []) == []

            assert a.d.fragments.by_vector_ids(s, ["vec-a", "vec-b", "nope"]) |> ids() ==
                     ~w(d1:v10:0 d1:v2:2 d1:v2:10 d2:v1:0)

            assert a.d.fragments.by_vector_ids(s, ["vec-other"]) |> ids() == ~w(d3:v1:0)
            assert a.d.fragments.by_vector_ids(s, []) == []
          end
        end
      end,
      quote location: :keep do
        import Tejente.Knowledge.Test.Contracts.Helpers

        describe "FragmentStore links" do
          test "CT5 links claims to fragments once, and reads them both ways in order" do
            a = adapters()
            s = a.d.scope

            write(a, fn tx ->
              :ok =
                a.d.fragments.save_all(tx, [
                  fragment("d2", 1, 0),
                  fragment("d1", 10, 0),
                  fragment("d1", 2, 0)
                ])

              :ok = a.d.fragments.link(tx, "claim_2", "d2:v1:0")
              :ok = a.d.fragments.link(tx, "claim_2", "d1:v10:0")
              :ok = a.d.fragments.link(tx, "claim_2", "d1:v2:0")
              :ok = a.d.fragments.link(tx, "claim_1", "d1:v2:0")
              :ok = a.d.fragments.link(tx, "claim_2", "d1:v2:0")
            end)

            assert a.d.fragments.linked(s, "claim_2") |> ids() == ~w(d1:v2:0 d1:v10:0 d2:v1:0)
            assert a.d.fragments.linked(s, "claim_1") == [fragment("d1", 2, 0)]
            assert a.d.fragments.linked(s, "nope") == []

            assert a.d.fragments.claims_of(s, ["d1:v2:0", "d2:v1:0", "nope"]) == %{
                     "d1:v2:0" => ["claim_1", "claim_2"],
                     "d2:v1:0" => ["claim_2"]
                   }

            assert a.d.fragments.claims_of(s, []) == %{}
          end

          test "EV12 keeps the literal excerpt of each link, nil without one, and the first of a link" do
            a = adapters()
            s = a.d.scope
            excerpt = "  Señal de 8 cm,\nZona B "

            write(a, fn tx ->
              :ok = a.d.fragments.save_all(tx, [fragment("d1", 1, 10), fragment("d1", 1, 2)])
              :ok = a.d.fragments.link(tx, "claim_1", "d1:v1:10", excerpt)
              :ok = a.d.fragments.link(tx, "claim_1", "d1:v1:2", excerpt)
              :ok = a.d.fragments.link(tx, "claim_2", "d1:v1:2")
              :ok = a.d.fragments.link(tx, "claim_1", "d1:v1:2", "another excerpt")
            end)

            assert a.d.fragments.excerpts(s, "claim_1") ==
                     %{"d1:v1:2" => excerpt, "d1:v1:10" => excerpt}

            assert a.d.fragments.excerpts(s, "claim_2") == %{"d1:v1:2" => nil}
            assert a.d.fragments.excerpts(s, "nope") == %{}
            assert a.d.fragments.excerpts(other_scope(a), "claim_1") == %{}

            assert_raise RuntimeError, "boom", fn ->
              write(a, fn tx ->
                :ok = a.d.fragments.link(tx, "claim_3", "d1:v1:2", "discarded")
                assert a.d.fragments.excerpts(tx, "claim_3") == %{"d1:v1:2" => "discarded"}
                raise "boom"
              end)
            end

            assert a.d.fragments.excerpts(s, "claim_3") == %{}

            write(a, &assert([_, _] = a.d.fragments.delete_document(&1, "d1")))
            assert a.d.fragments.excerpts(s, "claim_1") == %{}
          end

          test "CT5 deletes the fragments of a document with their links, and returns them" do
            a = adapters()
            s = a.d.scope

            write(a, fn tx ->
              :ok =
                a.d.fragments.save_all(tx, [
                  fragment("d1", 10, 0),
                  fragment("d1", 2, 0),
                  fragment("d2", 1, 0)
                ])

              :ok = a.d.fragments.link(tx, "claim_1", "d1:v2:0")
              :ok = a.d.fragments.link(tx, "claim_1", "d2:v1:0")
            end)

            write(a, fn tx ->
              assert a.d.fragments.delete_document(tx, "d1") == [
                       fragment("d1", 2, 0),
                       fragment("d1", 10, 0)
                     ]

              assert a.d.fragments.delete_document(tx, "nope") == []
            end)

            assert a.d.fragments.list_document(s, "d1") == []
            assert a.d.fragments.claims_of(s, ["d1:v2:0"]) == %{}
            assert a.d.fragments.linked(s, "claim_1") |> ids() == ~w(d2:v1:0)

            # a fragment saved again under the same id starts with no claims
            write(a, &(:ok = a.d.fragments.save_all(&1, [fragment("d1", 2, 0)])))
            assert a.d.fragments.claims_of(s, ["d1:v2:0"]) == %{}
          end
        end
      end,
      quote location: :keep do
        import Tejente.Knowledge.Test.Contracts.Helpers

        describe "FragmentStore transactions and networks" do
          test "CT5 reads inside a transaction what it wrote, and discards all of it when it fails" do
            a = adapters()
            s = a.d.scope

            write(a, fn tx ->
              :ok = a.d.fragments.save_all(tx, [fragment("d1", 1, 0)])
              :ok = a.d.fragments.link(tx, "claim_1", "d1:v1:0")
            end)

            assert_raise RuntimeError, "boom", fn ->
              write(a, fn tx ->
                assert [_] = a.d.fragments.delete_document(tx, "d1")
                :ok = a.d.fragments.save_all(tx, [fragment("d2", 1, 0)])
                :ok = a.d.fragments.link(tx, "claim_2", "d2:v1:0")

                assert a.d.fragments.list_document(tx, "d1") == []
                assert a.d.fragments.list_version(tx, "d2", 1) |> ids() == ~w(d2:v1:0)
                assert a.d.fragments.get_many(tx, ["d2:v1:0"]) |> ids() == ~w(d2:v1:0)
                assert a.d.fragments.by_vector_ids(tx, ["vec-0"]) |> ids() == ~w(d2:v1:0)
                assert a.d.fragments.linked(tx, "claim_2") |> ids() == ~w(d2:v1:0)
                assert a.d.fragments.claims_of(tx, ["d2:v1:0"]) == %{"d2:v1:0" => ["claim_2"]}
                raise "boom"
              end)
            end

            assert a.d.fragments.list_document(s, "d1") == [fragment("d1", 1, 0)]
            assert a.d.fragments.list_document(s, "d2") == []
            assert a.d.fragments.claims_of(s, ["d1:v1:0"]) == %{"d1:v1:0" => ["claim_1"]}
            assert a.d.fragments.linked(s, "claim_2") == []
          end

          test "CT5 keeps the fragments of each network apart" do
            a = adapters()
            s = a.d.scope
            other = other_scope(a)

            write(a, fn tx ->
              :ok = a.d.fragments.save_all(tx, [fragment("d1", 1, 0)])
              :ok = a.d.fragments.link(tx, "claim_1", "d1:v1:0")
            end)

            assert a.d.fragments.list_document(other, "d1") == []
            assert a.d.fragments.list_version(other, "d1", 1) == []
            assert a.d.fragments.get_many(other, ["d1:v1:0"]) == []
            assert a.d.fragments.by_vector_ids(other, ["vec-0"]) == []
            assert a.d.fragments.linked(other, "claim_1") == []
            assert a.d.fragments.claims_of(other, ["d1:v1:0"]) == %{}

            tx = Tejente.Knowledge.Shared.Domain.Tx.new(other, ["regulations"])
            :ok = a.d.fragments.save_all(tx, [fragment("d1", 1, 0, text: "theirs")])
            :ok = a.d.fragments.link(tx, "claim_9", "d1:v1:0")
            assert [%{text: "theirs"}] = a.d.fragments.delete_document(tx, "d1")

            assert a.d.fragments.list_document(s, "d1") == [fragment("d1", 1, 0)]
            assert a.d.fragments.claims_of(s, ["d1:v1:0"]) == %{"d1:v1:0" => ["claim_1"]}
          end
        end
      end
    ]
  end
end
