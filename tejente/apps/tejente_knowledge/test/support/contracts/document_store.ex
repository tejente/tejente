defmodule Tejente.Knowledge.Test.Contracts.DocumentStoreContract do
  @moduledoc false

  defmacro __using__(_opts) do
    quote location: :keep do
      import Tejente.Knowledge.Test.Contracts.Helpers

      describe "DocumentStore" do
        test "CT2 gives back the document it was given, whole, and nil for one it does not hold" do
          a = adapters()

          version = %{
            number: 1,
            sha256: String.duplicate("a", 64),
            size: 120,
            media_type: "application/pdf",
            name: "norm.pdf",
            vault_ref: "vault/1",
            by: "marta",
            key: "k1",
            at: day(2),
            link: false
          }

          full =
            document("d1",
              description: "The norm.",
              tags: ["norm", "2026"],
              share_with: ["role:partner"],
              restricted: true,
              retain_until: DateTime.add(day(1), 300, :day),
              versions: [version],
              downloads: [%{by: "ana", at: day(3), version: 1}],
              status: :retired,
              retired_by: "luis",
              retired_at: day(4)
            )

          write(a, &(:ok = a.d.documents.save(&1, full)))

          assert same_instants(a.d.documents.get(a.d.scope, "d1")) == same_instants(full)
          assert a.d.documents.get(a.d.scope, "nope") == nil
        end

        test "CT2 lists the documents, retired ones included, of an area or of every area, in insertion order" do
          a = adapters()

          write(a, fn tx ->
            :ok = a.d.documents.save(tx, document("d1", area: "regulations"))
            :ok = a.d.documents.save(tx, document("d2", area: "projects", status: :retired))
            :ok = a.d.documents.save(tx, document("d3", area: "regulations"))
          end)

          list = &(a.d.documents.list(a.d.scope, &1) |> ids())
          assert list.(%{}) == ~w(d1 d2 d3)
          assert list.(%{area: nil}) == ~w(d1 d2 d3)
          assert list.(%{area: "regulations"}) == ~w(d1 d3)
          assert list.(%{area: "projects"}) == ~w(d2)
          assert list.(%{area: "building"}) == []
        end

        test "CT2 replaces the document on save, keeping its place and moving it between areas" do
          a = adapters()

          write(a, fn tx ->
            for id <- ~w(d1 d2), do: :ok = a.d.documents.save(tx, document(id))
          end)

          write(
            a,
            &(:ok = a.d.documents.save(&1, document("d1", title: "renamed", area: "projects")))
          )

          assert %{title: "renamed", area: "projects"} = a.d.documents.get(a.d.scope, "d1")
          assert a.d.documents.list(a.d.scope, %{area: "regulations"}) |> ids() == ~w(d2)
          assert a.d.documents.list(a.d.scope, %{}) |> ids() == ~w(d1 d2)
        end

        test "CT2 reads the documents among some ids, ignoring the unknown ones and the empty list" do
          a = adapters()

          write(a, fn tx ->
            for id <- ~w(d1 d2 d3), do: :ok = a.d.documents.save(tx, document(id))
          end)

          many = &(a.d.documents.get_many(a.d.scope, &1) |> ids() |> Enum.sort())
          assert many.(["d3", "d1", "nope"]) == ~w(d1 d3)
          assert many.([]) == []
          assert many.(["nope"]) == []
        end

        test "CT2 discards what a failed transaction saved" do
          a = adapters()
          write(a, &(:ok = a.d.documents.save(&1, document("d1"))))

          assert_raise RuntimeError, "boom", fn ->
            a.d.uow.in_area(a.d.scope, "regulations", fn tx ->
              :ok = a.d.documents.save(tx, document("d1", title: "inside"))
              :ok = a.d.documents.save(tx, document("d2"))
              assert a.d.documents.get(tx, "d1").title == "inside"
              raise "boom"
            end)
          end

          assert a.d.documents.get(a.d.scope, "d1").title == "d1"
          assert a.d.documents.list(a.d.scope, %{}) |> ids() == ~w(d1)
        end

        test "CT2 keeps the documents of each network apart" do
          a = adapters()
          other = other_scope(a)
          write(a, &(:ok = a.d.documents.save(&1, document("d1"))))

          assert a.d.documents.get(other, "d1") == nil
          assert a.d.documents.get_many(other, ["d1"]) == []
          assert a.d.documents.list(other, %{}) == []
        end
      end
    end
  end
end
