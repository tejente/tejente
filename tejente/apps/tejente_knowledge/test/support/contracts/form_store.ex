defmodule Tejente.Knowledge.Test.Contracts.FormStoreContract do
  @moduledoc false

  defmacro __using__(_opts) do
    [
      quote location: :keep do
        import Tejente.Knowledge.Test.Contracts.Helpers

        describe "FormStore forms and versions" do
          test "CT5 gives back a form and a version as given, and nil for what it does not hold" do
            a = adapters()
            s = a.d.scope
            f = form("f1", state: :published, version: 1, draft: nil, visibility: :listed)

            v =
              form_version("f1", 1, state: :published, published_by: "boss", published_at: day(2))

            write(a, fn tx ->
              :ok = a.d.forms.save(tx, f)
              :ok = a.d.forms.save_version(tx, v)
              :ok = a.d.forms.save_version(tx, form_version("f1", 2))
            end)

            assert same_instants(a.d.forms.get(s, "f1")) == same_instants(f)
            assert same_instants(a.d.forms.get_version(s, "f1", 1)) == same_instants(v)
            assert Enum.map(a.d.forms.versions(s, "f1"), & &1.number) == [1, 2]
            assert a.d.forms.get(s, "nope") == nil
            assert a.d.forms.get_version(s, "f1", 3) == nil
            assert a.d.forms.versions(s, "nope") == []
          end

          test "CT5 lists forms in creation order, by area, state and id" do
            a = adapters()

            write(a, fn tx ->
              :ok = a.d.forms.save(tx, form("f3"))
              :ok = a.d.forms.save(tx, form("f1", area: "projects", state: :published))
              :ok = a.d.forms.save(tx, form("f2", area: "building", state: :archived))
            end)

            write(a, &(:ok = a.d.forms.save(&1, form("f3", state: :paused))))

            list = &(a.d.forms.list(a.d.scope, &1) |> ids())
            assert list.(%{}) == ~w(f3 f1 f2)
            assert list.(%{areas: ["regulations", "building"]}) == ~w(f3 f2)
            assert list.(%{states: [:published, :paused]}) == ~w(f3 f1)
            assert list.(%{ids: ["f2", "f1", "nope"]}) == ~w(f1 f2)
            assert list.(%{areas: []}) == []
          end

          test "FM7 holds one published or paused form in an area" do
            a = adapters()

            write(a, fn tx ->
              :ok = a.d.forms.save(tx, form("f1", state: :paused))
              :ok = a.d.forms.save(tx, form("f2"))
              :ok = a.d.forms.save(tx, form("f3", state: :archived))
            end)

            assert_refused(
              a,
              "forms_one_published_per_area",
              &(:ok = a.d.forms.save(&1, form("f2", state: :published)))
            )

            write(a, fn tx ->
              :ok = a.d.forms.save(tx, form("f1", state: :archived))
              :ok = a.d.forms.save(tx, form("f2", state: :published))
              :ok = a.d.forms.save(tx, form("f4", area: "projects", state: :published))
            end)
          end
        end
      end,
      quote location: :keep do
        import Tejente.Knowledge.Test.Contracts.Helpers

        describe "FormStore submissions and days" do
          test "CT5 gives back a submission with its data, and none once it has none" do
            a = adapters()
            s = a.d.scope
            sent = submission("s1", origin: :link, submitted_by: nil)
            write(a, &(:ok = a.d.forms.save_submission(&1, sent)))

            assert same_instants(a.d.forms.get_submission(s, "s1")) == same_instants(sent)
            assert a.d.forms.get_submission(s, "nope") == nil

            gone = %{sent | state: :deleted, data: nil, deleted_by: "boss", deleted_at: day(12)}
            write(a, &(:ok = a.d.forms.save_submission(&1, gone)))
            assert same_instants(a.d.forms.get_submission(s, "s1")) == same_instants(gone)
          end

          test "FM41 CT5 finds a submission by the case it opened and says which codes a form used" do
            a = adapters()
            s = a.d.scope
            sent = submission("s1", case_id: "case_1", case_code: "ABC234")
            write(a, &(:ok = a.d.forms.save_submission(&1, sent)))

            assert a.d.forms.submission_of_case(s, "case_1").id == "s1"
            assert a.d.forms.submission_of_case(s, "case_2") == nil
            assert a.d.forms.code_taken?(s, "form_1", "ABC234")
            refute a.d.forms.code_taken?(s, "form_1", "XYZ789")
            refute a.d.forms.code_taken?(s, "form_2", "ABC234")
          end

          test "CT5 pages the submissions of a form, newest first, by state, origin and date" do
            a = adapters()

            write(a, fn tx ->
              for {id, fields} <- [
                    {"s1", [submitted_at: day(1)]},
                    {"s2", [submitted_at: day(2), state: :processed]},
                    {"s3", [submitted_at: day(3), origin: :web]},
                    {"other", [form_id: "form_2"]}
                  ],
                  do: :ok = a.d.forms.save_submission(tx, submission(id, fields))
            end)

            page = fn extra ->
              found =
                a.d.forms.list_submissions(
                  a.d.scope,
                  Map.merge(%{form_id: "form_1", limit: 10}, extra)
                )

              Enum.map(found, & &1.submission.id)
            end

            assert page.(%{}) == ~w(s3 s2 s1)
            assert page.(%{limit: 2}) == ~w(s3 s2)

            [_, %{seq: seq}] =
              a.d.forms.list_submissions(a.d.scope, %{form_id: "form_1", limit: 2})

            assert page.(%{before: seq}) == ~w(s1)
            assert page.(%{states: [:processed]}) == ~w(s2)
            assert page.(%{origin: :web}) == ~w(s3)
            assert page.(%{since: day(2), until: day(2)}) == ~w(s2)
          end

          test "CT5 counts what waits by form, of the areas and forms asked for" do
            a = adapters()

            write(a, fn tx ->
              for {id, fields} <- [
                    {"s1", [submitted_at: day(2)]},
                    {"s2", [submitted_at: day(1)]},
                    {"s3", [state: :processed]},
                    {"s4", [form_id: "form_2", area: "projects"]}
                  ],
                  do: :ok = a.d.forms.save_submission(tx, submission(id, fields))
            end)

            waiting = fn filter ->
              a.d.forms.waiting(a.d.scope, filter)
              |> Enum.map(&{&1.form_id, &1.area, &1.count, same_instants(&1.since)})
              |> Enum.sort()
            end

            one = {"form_1", "regulations", 2, same_instants(day(1))}
            two = {"form_2", "projects", 1, same_instants(at())}
            assert waiting.(%{}) == [one, two]
            assert waiting.(%{areas: ["projects"]}) == [two]
            assert waiting.(%{ids: ["form_1"]}) == [one]
            assert waiting.(%{areas: []}) == []
          end

          test "CT5 gives the spam that still has data and was marked by a date" do
            a = adapters()

            write(a, fn tx ->
              for {id, fields} <- [
                    {"s1", [state: :spam, spam_at: day(1)]},
                    {"s2", [state: :spam, spam_at: day(5)]},
                    {"s3", [state: :spam, spam_at: day(1), data: nil]},
                    {"s4", []}
                  ],
                  do: :ok = a.d.forms.save_submission(tx, submission(id, fields))
            end)

            assert a.d.forms.unpurged_spam(a.d.scope, day(1)) |> ids() == ~w(s1)
            assert a.d.forms.unpurged_spam(a.d.scope, day(9)) |> ids() == ~w(s1 s2)
          end

          test "FM75 counts the submissions of an area that still hold their data" do
            a = adapters()
            s = a.d.scope
            assert a.d.forms.count_held(s, "regulations") == 0

            write(a, fn tx ->
              for {id, fields} <- [
                    {"s1", []},
                    {"s2", [state: :spam, spam_at: day(1)]},
                    {"s3", [state: :deleted, data: nil]},
                    {"s4", [area: "projects"]}
                  ],
                  do: :ok = a.d.forms.save_submission(tx, submission(id, fields))
            end)

            assert a.d.forms.count_held(s, "regulations") == 2
            assert a.d.forms.count_held(s, "projects") == 1
            assert a.d.forms.count_held(s, "building") == 0
          end

          test "CT5 keeps the count of each day of a form apart" do
            a = adapters()
            s = a.d.scope
            assert a.d.forms.day(s, "form_1", ~D[2026-12-10]) == form_day(0)

            day = %{sent: 80, told_near: true, told_full: false}
            write(a, &(:ok = a.d.forms.save_day(&1, "form_1", ~D[2026-12-10], form_day(1))))
            write(a, &(:ok = a.d.forms.save_day(&1, "form_1", ~D[2026-12-10], day)))

            assert a.d.forms.day(s, "form_1", ~D[2026-12-10]) == day
            assert a.d.forms.day(s, "form_1", ~D[2026-12-11]) == form_day(0)
            assert a.d.forms.day(s, "form_2", ~D[2026-12-10]) == form_day(0)
          end
        end
      end,
      quote location: :keep do
        import Tejente.Knowledge.Test.Contracts.Helpers

        describe "FormStore open links" do
          test "FM60 CT5 keeps an open link, finds it by the hash of its token and counts its days" do
            a = adapters()
            s = a.d.scope
            one = form_link("l1", token_hash: :crypto.hash(:sha256, "one"))
            two = form_link("l2", token_hash: :crypto.hash(:sha256, "two"))

            write(a, fn tx ->
              :ok = a.d.forms.save_link(tx, one)
              :ok = a.d.forms.save_link(tx, two)
              :ok = a.d.forms.save_link(tx, %{one | uses: 3, last_used_at: day(2)})
            end)

            found = a.d.forms.find_link(s, one.token_hash)
            assert {found.id, found.uses} == {"l1", 3}
            assert a.d.forms.find_link(s, :crypto.hash(:sha256, "three")) == nil
            assert same_instants(a.d.forms.get_link(s, "l2")) == same_instants(two)
            assert a.d.forms.get_link(s, "nope") == nil
            assert Enum.map(a.d.forms.list_links(s, "form_1"), & &1.id) == ~w(l1 l2)
            assert a.d.forms.list_links(s, "form_2") == []

            write(a, &(:ok = a.d.forms.save_link_day(&1, "l1", ~D[2026-12-10], form_day(2))))
            assert a.d.forms.link_day(s, "l1", ~D[2026-12-10]) == form_day(2)
            assert a.d.forms.link_day(s, "l1", ~D[2026-12-11]) == form_day(0)
            assert a.d.forms.link_day(s, "l2", ~D[2026-12-10]) == form_day(0)
            assert a.d.forms.day(s, "form_1", ~D[2026-12-10]) == form_day(0)
          end

          test "FM59 CT5 reads what several links got in a day at once" do
            a = adapters()
            s = a.d.scope
            date = ~D[2026-12-10]

            write(a, fn tx ->
              :ok = a.d.forms.save_link_day(tx, "l1", date, form_day(2))
              :ok = a.d.forms.save_link_day(tx, "l2", date, form_day(5))
              :ok = a.d.forms.save_link_day(tx, "l3", ~D[2026-12-11], form_day(7))
            end)

            assert a.d.forms.link_days(s, ~w(l1 l2 l3 l4), date) ==
                     %{"l1" => form_day(2), "l2" => form_day(5)}

            assert a.d.forms.link_days(s, [], date) == %{}
          end

          test "FM72 CT5 pages the submissions that came by one link" do
            a = adapters()

            write(a, fn tx ->
              :ok = a.d.forms.save_submission(tx, submission("s1", origin: :link, link_id: "l1"))
              :ok = a.d.forms.save_submission(tx, submission("s2", origin: :link, link_id: "l2"))
              :ok = a.d.forms.save_submission(tx, submission("s3"))
            end)

            page = %{form_id: "form_1", limit: 10, link: "l1"}
            assert [%{submission: %{id: "s1"}}] = a.d.forms.list_submissions(a.d.scope, page)
          end
        end
      end
    ]
  end
end
