defmodule Tejente.Knowledge.Test.Contracts.WorkCountContract do
  @moduledoc false

  defmacro __using__(_opts) do
    quote location: :keep do
      import Tejente.Knowledge.Test.Contracts.Helpers

      describe "WorkStore count_by_area" do
        test "DG15 counts the works of the areas in the given states, by area" do
          a = adapters()

          work = fn id, area, state ->
            struct!(Tejente.Knowledge.Work.Domain.Work,
              id: id,
              area: area,
              title: id,
              state: state,
              author: "marta",
              created_at: day(1),
              updated_at: day(1)
            )
          end

          works = [
            work.("w1", "regulations", :open),
            work.("w2", "regulations", :in_progress),
            work.("w3", "regulations", :blocked),
            work.("w4", "regulations", :done),
            work.("w5", "projects", :open),
            work.("w6", "building", :open)
          ]

          write(a, fn tx -> for w <- works, do: :ok = a.d.work.save(tx, w) end)

          states = [:open, :in_progress, :blocked]

          assert a.d.work.count_by_area(a.d.scope, ["regulations", "projects"], states) ==
                   %{"regulations" => 3, "projects" => 1}

          assert a.d.work.count_by_area(a.d.scope, [], states) == %{}
        end
      end
    end
  end
end
