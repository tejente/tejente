defmodule Tejente.Knowledge.Test.Contracts.DocumentStoreContract do
  @moduledoc false
  import ExUnit.Assertions
  import Tejente.Knowledge.Test.Contracts.Helpers

  @doc "PF3: the claims whose source keeps a content of the vault, whatever their state."
  def assert_claims_of_content(a) do
    source = &%{mode: :hybrid, location: "drive://a.pdf", vault_ref: &1, document_id: &2}

    claims = [
      claim("claim_1", source: source.("sha:1", "d1")),
      claim("claim_2", source: source.("sha:1", nil), state: :archived, area: "projects"),
      claim("claim_3", source: source.("sha:11", "d1")),
      claim("claim_4")
    ]

    write(a, fn tx -> for c <- claims, do: :ok = a.d.claims.save(tx, c) end)

    list = &(a.d.claims.list(a.d.scope, &1) |> ids())
    assert list.(%{vault_ref: "sha:1"}) == ~w(claim_1 claim_2)
    assert list.(%{vault_ref: "sha:1", area: "projects"}) == ~w(claim_2)
    assert list.(%{vault_ref: "sha:"}) == []
  end

  @doc "PF4: the documents with a version of this fingerprint."
  def assert_documents_of_content(a) do
    versions = &for({sha, n} <- Enum.with_index(&1, 1), do: %{number: n, sha256: sha})

    write(a, fn tx ->
      save = &(:ok = a.d.documents.save(tx, document(&1, &2)))
      save.("d1", versions: versions.(["aa", "bb"]))
      save.("d2", versions: versions.(["bb"]), area: "projects")
      save.("d3", versions: versions.(["bbb"]))
    end)

    list = &(a.d.documents.list(a.d.scope, &1) |> ids())
    assert list.(%{sha256: "bb"}) == ~w(d1 d2)
    assert list.(%{sha256: "bb", area: "regulations"}) == ~w(d1)
    assert list.(%{sha256: "b"}) == []
  end

  defmacro __using__(_opts) do
    quote location: :keep do
      import Tejente.Knowledge.Test.Contracts.Helpers

      describe "DocumentStore" do
        test "PF3 the claims that keep a content of the vault are found by it",
          do: unquote(__MODULE__).assert_claims_of_content(adapters())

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

        test "PF3 lists the documents that hold a content, and those whose custody has ended" do
          a = adapters()
          versions = &for({ref, n} <- Enum.with_index(&1, 1), do: %{number: n, vault_ref: ref})

          write(a, fn tx ->
            save = &(:ok = a.d.documents.save(tx, document(&1, &2)))
            save.("d1", versions: versions.(["sha:1", "sha:2"]), retain_until: day(5))
            save.("d2", versions: versions.(["sha:2"]), status: :retired, retain_until: day(5))
            save.("d3", versions: versions.(["sha:22"]), area: "projects", retain_until: day(6))
            save.("d4", [])
          end)

          list = &(a.d.documents.list(a.d.scope, &1) |> ids())
          assert list.(%{vault_ref: "sha:2"}) == ~w(d1 d2)
          assert list.(%{vault_ref: "sha:22"}) == ~w(d3)
          assert list.(%{vault_ref: "sha:"}) == []
          assert list.(%{vault_ref: "sha:22", area: "regulations"}) == []

          assert list.(%{retained_until: day(4)}) == []
          assert list.(%{retained_until: day(5)}) == ~w(d1)
          assert list.(%{retained_until: day(9)}) == ~w(d1 d3)
        end

        test "PF4 lists the documents of an area with a version of some content",
          do: unquote(__MODULE__).assert_documents_of_content(adapters())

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
