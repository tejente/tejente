defmodule Tejente.Knowledge.Test.Contracts.ReviewReadsContract do
  @moduledoc """
  PF28: the reads the review, the skills, `explore` and the tray sources ask for many objects at once. Each
  gives what reading them one by one gave, nothing of another network, and nothing when nothing is asked.
  """

  defmacro __using__(_opts) do
    [
      quote location: :keep do
        import Tejente.Knowledge.Test.Contracts.Helpers

        describe "reads of the review at once" do
          test "PF28 lists the claims and the gaps of several areas, and none of no area" do
            a = adapters()

            save_claims(a, [
              claim("claim_1"),
              claim("claim_2", area: "projects"),
              claim("claim_3", area: "building-solutions"),
              claim("claim_4", area: "projects", state: :proposed)
            ])

            write(a, fn tx ->
              :ok = a.d.gaps.save(tx, gap("gap_1"))
              :ok = a.d.gaps.save(tx, gap("gap_2", area: "projects"))
              :ok = a.d.gaps.save(tx, gap("gap_3", area: nil))
            end)

            claims = &ids(a.d.claims.list(a.d.scope, &1))
            assert claims.(%{areas: ["projects", "regulations"]}) == ~w(claim_1 claim_2 claim_4)
            assert claims.(%{areas: ["projects"], states: [:active]}) == ["claim_2"]
            assert claims.(%{areas: []}) == []
            assert a.d.claims.list(other_scope(a), %{areas: ["regulations"]}) == []

            gaps = &ids(a.d.gaps.list(a.d.scope, &1))
            assert gaps.(%{areas: ["projects", "regulations"]}) == ~w(gap_1 gap_2)
            assert gaps.(%{areas: []}) == []
            assert a.d.gaps.list(other_scope(a), %{areas: ["regulations"]}) == []
          end

          test "PF28 gives the disputes and the revisions among the ids asked" do
            a = adapters()

            write(a, fn tx ->
              :ok = a.d.disputes.save(tx, dispute("dispute_1"))
              :ok = a.d.disputes.save(tx, dispute("dispute_2", claim: "claim_2", open: false))
              :ok = a.d.pointers.save(tx, pointer("p1"))
              :ok = a.d.pointers.save_revision(tx, pointer_revision("r1"))
              :ok = a.d.pointers.save_revision(tx, pointer_revision("r2"))
            end)

            disputes = &(a.d.disputes.get_many(a.d.scope, &1) |> ids() |> Enum.sort())
            assert disputes.(["dispute_2", "nope", "dispute_1"]) == ~w(dispute_1 dispute_2)
            assert disputes.([]) == []
            assert a.d.disputes.get_many(other_scope(a), ["dispute_1"]) == []

            revisions = &(a.d.pointers.get_revisions(a.d.scope, &1) |> ids() |> Enum.sort())
            assert revisions.(["r2", "nope"]) == ["r2"]
            assert revisions.([]) == []
            assert a.d.pointers.get_revisions(other_scope(a), ["r1"]) == []
          end

          test "PF28 gives the skills among the ids, their versions and what is carried of them" do
            a = adapters()

            write(a, fn tx ->
              for id <- ~w(s1 s2 s3), do: :ok = a.d.skills.save(tx, skill(id))
              :ok = a.d.skills.save_version(tx, skill_version("v1"))
              :ok = a.d.skills.save_version(tx, skill_version("v2", skill_id: "s2"))
              :ok = a.d.skills.save_version(tx, skill_version("v3", version: "1.1.0"))
              :ok = a.d.skills.save_install(tx, skill_install("i1"))
              :ok = a.d.skills.save_install(tx, skill_install("i2", skill_id: "s3"))
            end)

            assert a.d.skills.get_many(a.d.scope, ~w(s2 nope s1)) |> ids() |> Enum.sort() ==
                     ~w(s1 s2)

            assert ids(a.d.skills.versions_of(a.d.scope, ~w(s2 s1))) == ~w(v1 v2 v3)
            assert ids(a.d.skills.installs_for(a.d.scope, ~w(s3 s1 s2))) == ~w(i1 i2)

            for read <- [
                  &a.d.skills.get_many(&1, &2),
                  &a.d.skills.versions_of(&1, &2),
                  &a.d.skills.installs_for(&1, &2)
                ] do
              assert read.(a.d.scope, []) == []
              assert read.(other_scope(a), ["s1"]) == []
            end

            # the calls above are made through captures: these are the ones the coverage reads
            assert a.d.skills.get_many(a.d.scope, []) == []
            assert a.d.skills.versions_of(a.d.scope, []) == []
            assert a.d.skills.installs_for(a.d.scope, []) == []
          end
        end
      end,
      quote location: :keep do
        import Tejente.Knowledge.Test.Contracts.Helpers

        describe "searches and walks at once" do
          test "PF28 gives the cached questions of several claim versions" do
            a = adapters()
            :ok = a.d.questions.save(a.d.scope, "claim_1", 1, ["one?", "uno?"])
            :ok = a.d.questions.save(a.d.scope, "claim_1", 2, ["two?"])
            :ok = a.d.questions.save(a.d.scope, "claim_2", 1, ["other?"])

            assert a.d.questions.get_many(a.d.scope, [
                     {"claim_1", 1},
                     {"claim_2", 1},
                     {"claim_2", 2}
                   ]) ==
                     %{{"claim_1", 1} => ["one?", "uno?"], {"claim_2", 1} => ["other?"]}

            assert a.d.questions.get_many(a.d.scope, []) == %{}
            assert a.d.questions.get_many(other_scope(a), [{"claim_1", 1}]) == %{}
          end

          test "PF28 walks from several claims at once, each as on its own" do
            a = adapters() |> diamond()

            for {direction, depth, except} <- [{:down, 1, []}, {:down, 3, []}, {:up, 2, []}] do
              opts = %{direction: direction, depth: depth, types: nil, except_areas: except}
              starts = ~w(a d nope)

              assert a.d.graph.walk_each(a.d.scope, starts, opts) ==
                       Map.new(starts, &{&1, a.d.graph.walk(a.d.scope, &1, opts)})
            end

            opts = %{direction: :down, depth: 1, types: [:depends_on]}
            assert a.d.graph.walk_each(a.d.scope, [], opts) == %{}
            assert a.d.graph.walk_each(other_scope(a), ["a"], opts) == %{"a" => []}
          end

          test "PF28 searches several questions by words at once, each as on its own" do
            a = adapters() |> lexical_index()

            for filter <- [
                  %{},
                  %{areas: ["regulations"], kinds: [:claim], origins: [:text, :alias]}
                ] do
              questions = ["lana mineral", "zona transmitancia", "nothing", ""]

              assert a.d.lexical.search_each(a.d.scope, questions, 5, filter) ==
                       Enum.map(questions, &a.d.lexical.search(a.d.scope, &1, 5, filter))
            end

            # more than one statement takes: each keeps its place
            many =
              List.duplicate(["lana mineral", "zona transmitancia", "nothing"], 4)
              |> Enum.concat()

            assert a.d.lexical.search_each(a.d.scope, many, 5, %{}) ==
                     Enum.map(many, &a.d.lexical.search(a.d.scope, &1, 5, %{}))

            assert a.d.lexical.search_each(a.d.scope, [], 5, %{}) == []
            assert a.d.lexical.search_each(other_scope(a), ["lana"], 5, %{}) == [[]]
          end

          # PF29: the adapter may search them in several statements, and answers as in one
          test "PF29 searches many vectors, each as on its own and in their order" do
            a = adapters() |> vector_index()
            vectors = for n <- 0..94, do: at_angle(n)

            assert a.d.vectors.nearest_each(a.d.scope, vectors, 2, %{kinds: [:claim]}) ==
                     Enum.map(vectors, &a.d.vectors.nearest(a.d.scope, &1, 2, %{kinds: [:claim]}))
          end

          test "PF28 lists the usage without the question vectors when they are not asked for" do
            a = adapters()

            :ok =
              a.d.usage.record(a.d.scope, usage(vector: axis(1), model: "m", result_ids: ["c1"]))

            assert [%{vector: _}] = a.d.usage.list(a.d.scope, %{})
            assert [without] = a.d.usage.list(a.d.scope, %{vector: false})
            refute Map.has_key?(without, :vector)
            assert without.result_ids == ["c1"]
          end
        end
      end
    ]
  end
end
