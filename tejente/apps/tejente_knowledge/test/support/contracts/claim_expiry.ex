defmodule Tejente.Knowledge.Test.Contracts.ClaimExpiryContract do
  @moduledoc false

  defmodule HidesSecret do
    @moduledoc "Everyone sees everything but the claims whose visibility is `secret`."
    def can_see?(_scope, _actor, %{visibility: visibility}), do: visibility != "secret"
  end

  defmodule Counting do
    @moduledoc "The claim store of the test noting the size of each page of claims by end read."
    def over(store), do: Process.put(__MODULE__, {store, []})
    def pages, do: __MODULE__ |> Process.get() |> elem(1) |> Enum.reverse()

    # for the calculation that reads them all
    def list(r, filter), do: elem(Process.get(__MODULE__), 0).list(r, filter)

    def list_by_expiry(r, areas, states, from, limit) do
      {store, pages} = Process.get(__MODULE__)
      found = store.list_by_expiry(r, areas, states, from, limit)
      Process.put(__MODULE__, {store, [length(found) | pages]})
      found
    end
  end

  defmacro __using__(_opts) do
    [
      quote location: :keep do
        import Tejente.Knowledge.Test.Contracts.Helpers

        alias Tejente.Knowledge.Shared.Application.ReviewQueue
        alias Tejente.Knowledge.Shared.Domain.IsoDuration
        alias Tejente.Knowledge.Test.Contracts.ClaimExpiryContract.{Counting, HidesSecret}

        describe "claims by end" do
          @now ~U[2026-12-10 10:00:00Z]

          defp ending(id, until, fields \\ []),
            do: claim(id, [state: :active, valid_until: until] ++ fields)

          defp keep(a, claims),
            do:
              Enum.each(claims, fn c ->
                write(a, fn tx -> a.d.claims.save(tx, c) end)
              end)

          defp later(days), do: DateTime.add(@now, days * 86_400)

          # what `next_expiring` answered before it paged: every claim of the areas read
          defp every_claim(d, areas, now, warning) do
            duration = IsoDuration.new!(warning)
            horizon = IsoDuration.add(now, duration)

            for area <- areas,
                c <- d.claims.list(d.scope, %{area: area, states: [:active, :suspect]}),
                c.kind == :claim and c.valid_until != nil,
                DateTime.compare(c.valid_until, horizon) == :gt,
                d.access.can_see?(d.scope, nil, c) do
              span =
                DateTime.diff(
                  IsoDuration.add(c.valid_until, duration),
                  c.valid_until,
                  :microsecond
                )

              DateTime.add(c.valid_until, -span, :microsecond)
            end
            |> Enum.min(DateTime, fn -> nil end)
          end

          defp next(a, areas, warning) do
            d = %{a.d | access: HidesSecret, config: %{a.d.config | expiry_warning: warning}}
            found = ReviewQueue.next_expiring(d, nil, areas, @now)

            assert same_instants(found) == same_instants(every_claim(d, areas, @now, warning))
            found
          end

          test "PF24 lists the claims of some areas and states by end, ties by first save, in pages" do
            a = adapters()
            s = a.d.scope

            keep(a, [
              ending("c-late", later(30)),
              ending("c-first", later(20)),
              ending("c-tie", later(20), state: :suspect),
              ending("c-proposed", later(21), state: :proposed),
              ending("c-other-area", later(22), area: "projects"),
              ending("c-passed", later(5)),
              ending("c-after", later(10)),
              claim("c-endless", state: :active)
            ])

            page = fn from, limit ->
              a.d.claims.list_by_expiry(s, ["regulations"], [:active, :suspect], from, limit)
            end

            ids = fn found -> Enum.map(found, fn {c, _} -> c.id end) end

            # after an instant: the claim ending exactly then is left out
            first = page.(later(10), 2)
            assert ids.(first) == ["c-first", "c-tie"]

            {_, cursor} = List.last(first)
            assert ids.(page.(cursor, 2)) == ["c-late"]

            {_, cursor} = hd(first)
            assert ids.(page.(cursor, 10)) == ["c-tie", "c-late"]

            assert ids.(page.(later(40), 10)) == []
            assert a.d.claims.list_by_expiry(s, [], [:active], later(1), 10) == []

            assert a.d.claims.list_by_expiry(
                     other_scope(a),
                     ["regulations"],
                     [:active],
                     later(1),
                     10
                   ) ==
                     []
          end

          test "PF24 the next claim to warn is not the first to end when warnings differ by claim" do
            a = adapters()

            # a month is 28 days before 28 February 2027 and 31 before 1 March: the later end warns first.
            # A page of claims ending on the 28th stands before it.
            early = for n <- 1..7, do: ending("c-feb-#{n}", ~U[2027-02-28 10:00:00Z])
            keep(a, early ++ [ending("c-mar", ~U[2027-03-01 10:00:00Z])])

            assert same_instants(next(a, ["regulations"], "P1M")) ==
                     same_instants(~U[2027-01-29 10:00:00Z])
          end

          test "PF24 passes by the claims the actor does not see and those already in warning" do
            a = adapters()

            keep(
              a,
              [ending("c-warned", later(3)), ending("c-edge", later(14))] ++
                for(n <- 1..12, do: ending("c-hidden-#{n}", later(20 + n), visibility: "secret")) ++
                [
                  ending("c-pointer", later(34), kind: :change),
                  ending("c-expired", later(35), state: :expired),
                  ending("c-shown", later(40)),
                  ending("c-next", later(41))
                ]
            )

            assert same_instants(next(a, ["regulations"], "P14D")) == same_instants(later(26))
            assert same_instants(next(a, ["regulations"], "P30D")) == same_instants(later(10))
            assert next(a, ["projects"], "P14D") == nil
            assert next(a, [], "P14D") == nil
          end

          test "PF24 answers nothing when no claim the actor sees is left to warn" do
            a = adapters()
            keep(a, for(n <- 1..8, do: ending("c-#{n}", later(30 + n), visibility: "secret")))

            assert next(a, ["regulations"], "P14D") == nil
          end
        end
      end,
      quote location: :keep do
        describe "claims by end, pages read" do
          # the answer, which is the one of reading them all, and the claims of each page it read
          defp paged(a, warning) do
            Counting.over(a.d.claims)
            found = next(%{a | d: %{a.d | claims: Counting}}, ["regulations"], warning)
            {found && same_instants(found), Counting.pages()}
          end

          test "PF25 however many claims end where the first one does, one page is read" do
            a = adapters()
            keep(a, for(n <- 1..60, do: ending("c-#{n}", ~U[2028-02-15 10:00:00Z])))

            for warning <- ~w(P14D P1M P1Y) do
              assert {_, [5]} = paged(a, warning), warning
            end
          end

          test "PF25 with a warning in months, jumps to the later end that warns first" do
            a = adapters()

            same =
              for n <- 1..40, do: ending("c-feb-#{n}", DateTime.add(~U[2027-02-28 10:00:00Z], n))

            keep(a, same ++ [ending("c-mar", ~U[2027-03-01 09:00:00Z])])

            assert {found, [5, 1]} = paged(a, "P1M")
            assert found == same_instants(~U[2027-01-29 09:00:00Z])
          end

          test "PF25 an actor who sees none of the claims reads them all in pages that double" do
            a = adapters()

            keep(a, for(n <- 1..80, do: ending("c-#{n}", later(40 + n), visibility: "secret")))

            assert {nil, [5, 10, 20, 40, 5]} = paged(a, "P1M")
          end
        end
      end
    ]
  end
end
