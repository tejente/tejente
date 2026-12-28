defmodule Tejente.Knowledge.WhoKnowsTest do
  # SPRINT-147: whom to ask about something, and the gap to leave when nobody answers.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture, except: [setup: 1]

  alias Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Claims.Application.{Decide, MoveClaim, Propose}
  alias Tejente.Knowledge.Entities.Application.{Create, DeclareType}
  alias Tejente.Knowledge.Gaps.Application.ReportGap
  alias Tejente.Knowledge.Search.Application.WhoKnows, as: Who
  alias Tejente.Knowledge.Search.Domain.WhoKnows
  alias Tejente.Knowledge.Shared.Domain.Area
  alias Tejente.Knowledge.Test.InMemory.Clock

  @question "How long does a building permit take in Alicante?"
  @permit "A building permit in Alicante takes three months."
  @fees "Building permit fees in Alicante are paid before submitting."
  @notice "A building permit in Alicante needs a published notice."

  defp ask(w, actor, fields \\ %{}, opts \\ %{entities: true}) do
    {:ok, result} = Who.run(w.d, actor, Map.merge(%{question: @question}, fields), opts)
    result
  end

  defp publish(w, author, text, extra \\ %{}, opts \\ %{}) do
    fields = Map.merge(%{area: "projects", text: text}, extra)
    {:ok, r} = Propose.run(w.d, author, cmd(fields), opts)

    case r do
      %{status: :published, claim_id: id} -> id
      %{status: :queued, claim_id: id} -> id
    end
  end

  defp approve(w, id, owner \\ "marta") do
    {:ok, %{results: [%{ok: true}]}} =
      Decide.run(w.d, owner, %{request_id: req(), ids: [id], action: :approve})

    id
  end

  defp person(result, actor), do: Enum.find(result.people, &(&1.actor == actor))
  defp actors(result), do: Enum.map(result.people, & &1.actor)
  defp wrote(result, actor), do: Enum.find(person(result, actor).reasons, &(&1.reason == :wrote))

  defp day(w, n), do: Clock.advance_days(w.env, n)

  defp set_actors(w, fun),
    do:
      Agent.update(w.env, fn state ->
        update_in(state, [:networks, network(), :actors], fun)
      end)

  defp entity(w, area, name, responsible) do
    {:ok, _} =
      DeclareType.run(w.d, owner_of(area), %{
        request_id: req(),
        area: area,
        name: "system",
        kind: :generic
      })

    {:ok, %{entity_id: id}} =
      Create.run(w.d, owner_of(area), %{
        request_id: req(),
        area: area,
        type: "system",
        name: name,
        responsible: responsible
      })

    id
  end

  describe "who comes out" do
    test "WN1 two authors come with number, ids and date of what they wrote, and the owner after" do
      w = setup()
      first = publish(w, "pedro", @permit)
      first_at = Clock.now(w.d.scope)
      day(w, 2)
      second = publish(w, "ana", @fees)
      third = publish(w, "ana", @notice)
      second_at = Clock.now(w.d.scope)

      r = ask(w, "rosa")

      assert actors(r) == ["ana", "pedro"]
      assert %{claims: 2, ids: ids, last: ^second_at} = wrote(r, "ana")
      assert Enum.sort(ids) == Enum.sort([second, third])
      assert %{claims: 1, ids: [^first], last: ^first_at} = wrote(r, "pedro")
      assert %{role: "role:partner", area: "projects", holders: ["marta"]} = r.owner
      assert r.not_shown == 0
    end

    test "WN1 gives at most 3 ids, the latest first, and at most 5 entries with the owner, saying how many are left" do
      w = setup()

      mine =
        for n <- 1..4 do
          day(w, 1)
          publish(w, "pedro", "A building permit in Alicante takes #{n} months.")
        end

      r = ask(w, "rosa")
      assert %{claims: 4, ids: ids} = wrote(r, "pedro")
      assert ids == mine |> Enum.reverse() |> Enum.take(3)

      for author <- ~w(marta luis eva rosa) do
        day(w, 1)
        publish(w, author, "A building permit in Alicante, says #{author}.")
      end

      r = ask(w, "ana")
      assert length(r.people) == 4
      assert r.not_shown == 1
      assert actors(r) == ~w(rosa eva luis marta)
    end

    test "WN2 who only imported the document or approved or moved a claim does not come as an author" do
      w = setup()

      publish(w, "ana", @permit, %{}, %{
        import: %{job: "job_1", batch: 0, ref: "a"},
        origin: :ingest,
        force_review: true
      })
      |> then(&approve(w, &1))

      publish(w, "luis", @fees, %{}, %{origin: :local, force_review: true})
      |> then(&approve(w, &1))

      written =
        publish(w, "pedro", @notice, %{}, %{force_review: true}) |> then(&approve(w, &1))

      {:ok, %{status: :moved}} =
        MoveClaim.run(w.d, "ana", %{
          request_id: req(),
          id: written,
          area: "building-solutions",
          reason: "it belongs there"
        })
        |> case do
          {:ok, %{status: :queued, proposal_id: id}} ->
            approve(w, id, "ana")
            {:ok, %{status: :moved}}

          other ->
            other
        end

      r = ask(w, "rosa")
      # marta approved, ana imported and moved, luis imported: only pedro wrote
      assert actors(r) == ["pedro"]
      assert %{claims: 1, ids: [^written]} = wrote(r, "pedro")
    end

    test "WN2 who wrote a later version comes with the date they wrote it, not the date of approval" do
      w = setup()

      claim =
        publish(w, "ana", @permit, %{}, %{
          import: %{job: "job_1", batch: 0, ref: "a"},
          origin: :ingest,
          force_review: true
        })
        |> then(&approve(w, &1))

      day(w, 3)

      change =
        publish(
          w,
          "pedro",
          "A building permit in Alicante takes four months.",
          %{
            type: :change,
            about: claim
          },
          %{force_review: true}
        )

      written_at = Clock.now(w.d.scope)
      day(w, 5)
      approve(w, change)

      r = ask(w, "rosa")
      assert actors(r) == ["pedro"]
      assert %{claims: 1, ids: [^claim], last: ^written_at} = wrote(r, "pedro")
    end

    test "WN3 the responsible of a named entity comes first, and once with both reasons" do
      w = setup()
      id = entity(w, "projects", "Urbanism Desk", "ana")
      publish(w, "pedro", "The Urbanism Desk takes a building permit in Alicante.")
      day(w, 1)
      publish(w, "rosa", "The Urbanism Desk opens a building permit in Alicante on Monday.")

      question = "Who handles a building permit at the Urbanism Desk in Alicante?"
      r = ask(w, "eva", %{question: question})
      assert ["ana" | rest] = actors(r)
      assert Enum.sort(rest) == ["pedro", "rosa"]

      assert [%{reason: :responsible, entity_id: ^id, entity: "Urbanism Desk"}] =
               person(r, "ana").reasons

      publish(w, "ana", "The Urbanism Desk answers a building permit in Alicante by mail.")
      r = ask(w, "eva", %{question: question})
      assert ["ana" | _] = actors(r)
      assert Enum.count(actors(r), &(&1 == "ana")) == 1
      assert [%{reason: :responsible}, %{reason: :wrote, claims: 1}] = person(r, "ana").reasons

      # a key that may not read entities is told nothing of them
      r = ask(w, "eva", %{question: question}, %{entities: false})
      refute Enum.any?(person(r, "ana").reasons, &(&1.reason == :responsible))
    end

    test "WN4 a former member, who no longer reads the area and the caller are not among the people" do
      areas = [
        %Area{id: "projects", owner: "role:partner", policy: policy(level: :open)},
        %Area{
          id: "bids",
          owner: "role:partner",
          policy: policy(level: :open, default_visibility: "role:partner")
        }
      ]

      w =
        Fixture.setup(
          areas: areas,
          actors: [
            %{id: "marta", kind: :person, roles: ["role:partner"]},
            %{id: "nuria", kind: :person, roles: ["role:partner"]},
            %{id: "leo", kind: :person, roles: ["role:partner"]},
            %{id: "pedro", kind: :person, roles: []}
          ]
        )

      publish(w, "marta", @permit, %{area: "bids"})
      publish(w, "nuria", @fees, %{area: "bids"})
      mine = publish(w, "leo", @notice, %{area: "bids"})

      assert actors(ask(w, "leo")) == ["marta", "nuria"] |> Enum.sort()
      assert %{claims: 1, ids: [^mine]} = hd(ask(w, "leo").you)

      # nuria left the network; marta stays but no longer reads the area of the bids
      set_actors(w, fn actors ->
        actors
        |> Map.delete("nuria")
        |> put_in(["marta", :roles], [])
        |> put_in(["pedro", :roles], ["role:partner"])
      end)

      r = ask(w, "pedro")
      assert actors(r) == ["leo"]
      assert r.you == nil
      assert r.owner.holders == ["leo", "pedro"]
    end

    test "WN5 a question far from everything says that nobody is clear and invents no one" do
      w = setup()
      publish(w, "pedro", @permit)

      r = ask(w, "rosa", %{question: "Which tide opens the old harbour gate?"})
      assert r.people == []
      assert r.outcome == :none
      assert r.owner == nil

      # the area asked for is the closest one, and an owner role nobody holds is said
      set_actors(w, &Map.delete(&1, "marta"))

      r =
        ask(w, "rosa", %{
          question: "Which tide opens the old harbour gate?",
          areas: ["projects"]
        })

      assert r.people == []
      assert %{role: "role:partner", area: "projects", holders: []} = r.owner
    end

    test "WN6 with a door only its owner comes, with no person, number or date" do
      areas = [
        %Area{id: "projects", owner: "role:partner", policy: policy(level: :open)},
        %Area{
          id: "bids",
          owner: "role:partner",
          policy: policy(level: :open, default_visibility: "role:partner")
        }
      ]

      w =
        Fixture.setup(
          areas: areas,
          actors: [
            %{id: "marta", kind: :person, roles: ["role:partner"]},
            %{id: "pedro", kind: :person, roles: []}
          ],
          access: %{area_visibility: %{"bids" => :discoverable}}
        )

      publish(w, "marta", @permit, %{area: "bids"})

      r = ask(w, "pedro")
      assert r.people == []
      assert r.owner == nil
      assert [%{area: "bids", owner: "role:partner", visibility: "discoverable"} = door] = r.doors
      assert Map.keys(door) |> Enum.sort() == [:area, :notice, :owner, :visibility]
      assert %{area: "bids", similar: nil, role: "role:partner"} = r.gap
    end
  end

  describe "the gap" do
    test "WN7 with no answer and a similar gap it is shown with how many asked; without one, a gap is prepared" do
      w = setup()
      publish(w, "pedro", @permit)
      question = "How long does a demolition licence take in Elche?"

      r = ask(w, "rosa", %{question: question, areas: ["projects"]})
      assert r.outcome != :answered
      assert %{similar: nil, area: "projects", role: "role:partner", recordable: true} = r.gap

      for actor <- ~w(pedro eva) do
        {:ok, _} =
          ReportGap.run(w.d, actor, %{
            request_id: req(),
            question: question,
            suggested_area: "projects"
          })
      end

      r = ask(w, "rosa", %{question: question, areas: ["projects"]})
      assert %{similar: %{question: ^question, count: 2, area: "projects"}} = r.gap
    end

    test "WN7 no gap is prepared for an area that is retiring, which report_gap would refuse" do
      w = setup()
      publish(w, "pedro", @permit)
      question = "Who signs an appeal when a permit is denied in Alicante?"
      assert %{recordable: true} = ask(w, "rosa", %{question: question, areas: ["projects"]}).gap

      Agent.update(w.env, fn state ->
        update_in(state, [:networks, network(), :areas, "projects"], &%{&1 | status: :retiring})
      end)

      assert %{recordable: false} = ask(w, "rosa", %{question: question, areas: ["projects"]}).gap

      assert {:error, _} =
               ReportGap.run(w.d, "rosa", %{
                 request_id: req(),
                 question: question,
                 suggested_area: "projects"
               })
    end

    test "WN7 with no area, no gap is ready while an area the caller sees is retiring" do
      w = setup()
      publish(w, "pedro", @permit)
      question = "How long does a building permit in Alicante take?"
      nowhere = %{question: question, areas: ["nowhere"]}

      two = %{
        question: "Which tide opens the old harbour gate?",
        areas: ["projects", "regulations"]
      }

      assert %{area: nil, recordable: true} = ask(w, "rosa", nowhere).gap
      assert %{area: nil, recordable: true} = ask(w, "rosa", two).gap

      Agent.update(w.env, fn state ->
        update_in(state, [:networks, network(), :areas, "projects"], &%{&1 | status: :retiring})
      end)

      # report_gap would infer the retiring area from the claim, and refuse
      assert %{area: nil, recordable: false} = ask(w, "rosa", nowhere).gap
      assert %{area: nil, recordable: false} = ask(w, "rosa", two).gap

      assert {:error, _} = ReportGap.run(w.d, "rosa", %{request_id: req(), question: question})
    end

    test "WN7 with an answer there is no gap, and it names the claims that answer" do
      w = setup()
      claim = publish(w, "pedro", @permit)

      r = ask(w, "rosa", %{question: "How long does a building permit in Alicante take?"})
      assert r.outcome == :answered
      assert claim in r.answered_by
      assert r.gap == nil
    end

    test "WN8 a bare topic is not a gap ready to send" do
      assert WhoKnows.concrete?("How long does a building permit take in Alicante?")
      assert WhoKnows.concrete?("¿Cuánto tarda una licencia en Alicante?")
      refute WhoKnows.concrete?("building permits in Alicante")
      refute WhoKnows.concrete?("Building permits?")
      refute WhoKnows.concrete?("How long does it take? And who signs it?")
      refute WhoKnows.concrete?("Is it? Tell me everything about permits")

      w = setup()
      assert ask(w, "rosa", %{question: "building permits in Alicante"}).concrete == false
      assert ask(w, "rosa").concrete == true
    end

    test "WN9 writes nothing: no gap, event, notice or usage" do
      w = setup()
      publish(w, "pedro", @permit)
      before = db(w)

      ask(w, "rosa")
      ask(w, "rosa", %{question: "Which tide opens the old harbour gate?"})

      ask(w, "rosa", %{
        question: "Which tide opens the old harbour gate?",
        areas: ["projects"]
      })

      after_ = db(w)

      for key <- [:gaps, :events, :outbox] do
        assert Map.fetch!(after_, key) == Map.fetch!(before, key), inspect(key)
      end

      assert Agent.get(w.env, &get_in(&1, [:networks, network(), :usage])) == []
    end

    test "WN11 no language model and no answer judge is called" do
      w = setup()
      publish(w, "pedro", @permit)
      ask(w, "rosa")
      ask(w, "rosa", %{question: "building permits"})

      assert Agent.get(w.env, & &1.llm.calls) == []
      assert Agent.get(w.env, & &1.judge.calls) == []
    end

    test "WN12 a blank, forged or huge question is refused; unknown areas give nothing" do
      w = setup()
      publish(w, "pedro", @permit)

      for bad <- ["", "   ", "permit\u0000", nil, String.duplicate("a", 2001), 7] do
        assert {:error, %{code: code}} = Who.run(w.d, "rosa", %{question: bad})
        assert code in [:question_required, :invalid_input], inspect(bad)
      end

      for areas <- [["nowhere"], ["pro\u0000jects"], ["nowhere", "nowhere"]] do
        r = ask(w, "rosa", %{areas: areas})
        assert {r.people, r.owner} == {[], nil}, inspect(areas)
      end

      assert actors(ask(w, "rosa", %{areas: []})) == ["pedro"]

      # and so for whoever does not read every area: an unknown id is one they do not read
      areas = [
        %Area{id: "projects", owner: "role:partner", policy: policy(level: :open)},
        %Area{id: "bids", owner: "role:partner", policy: policy(level: :open)}
      ]

      w =
        Fixture.setup(
          areas: areas,
          actors: [
            %{id: "marta", kind: :person, roles: ["role:partner"]},
            %{id: "pedro", kind: :person, roles: []}
          ],
          access: %{area_visibility: %{"bids" => :invisible}, closed_areas: ["bids"]}
        )

      publish(w, "marta", @permit)

      for areas <- [["nowhere"], ["bids"], ["pro\u0000jects"]] do
        r = ask(w, "pedro", %{areas: areas})
        assert {r.people, r.owner, r.answered_by} == {[], nil, []}, inspect(areas)
      end
    end
  end
end
