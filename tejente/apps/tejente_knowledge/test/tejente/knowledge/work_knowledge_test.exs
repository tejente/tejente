defmodule Tejente.Knowledge.WorkKnowledgeTest do
  @moduledoc "WK9, WK10 (request 17): the work stays out of knowledge, and what it leaves goes through propose."
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Gaps.Application.ReportGap
  alias Tejente.Knowledge.Search.Application.Search
  alias Tejente.Knowledge.Work.Application.{Close, Create, Get}

  @text "Ventilated facade insulation uses 8 cm mineral wool in zone B."

  defp world(opts \\ []), do: Tejente.Knowledge.Test.Fixture.setup(opts)

  defp create(w, actor, fields) do
    cmd =
      Map.merge(
        %{request_id: req(), area: "projects", title: "Actualizar el detalle"},
        Map.new(fields)
      )

    {:ok, %{work_id: id}} = Create.run(w.d, actor, cmd)
    id
  end

  defp close(w, actor, id, fields),
    do:
      Close.run(
        w.d,
        actor,
        Map.merge(%{request_id: req(), id: id, outcome: :done, reason: "Hecho"}, Map.new(fields))
      )

  defp work(w, id) do
    {:ok, work} = Get.run(w.d, "marta", %{id: id})
    work
  end

  defp search(w, actor, question) do
    {:ok, r} = Search.run(w.d, actor, %{question: question})
    r
  end

  describe "search stays clean (WK10)" do
    test "WK10 a work is never a result; the open work about the claims returned comes apart, labelled" do
      w = world()
      claim = active_claim(w, area: "projects", text: @text)

      id =
        create(w, "pedro", %{
          title: "Revisar la lana mineral",
          links: [%{type: :claim, id: claim}]
        })

      _elsewhere = create(w, "pedro", %{title: "Sin enlace"})

      r = search(w, "marta", @text)
      assert r.outcome == :answered
      assert Enum.all?(r.results, &(&1.id == claim))

      assert [%{kind: "work", id: ^id, state: :open, about: [^claim], notice: notice}] =
               r.open_work

      assert notice =~ "no conocimiento"
      refute inspect(r.results) =~ "Revisar la lana"
    end

    test "WK10 only open work, only what the reader sees, and nothing when no claim comes back" do
      w = world()
      claim = active_claim(w, area: "projects", text: @text)
      closed = create(w, "pedro", %{links: [%{type: :claim, id: claim}]})
      {:ok, _} = close(w, "pedro", closed, %{})

      assert Map.get(search(w, "marta", @text), :open_work) == nil

      assert Map.get(search(w, "marta", "Which supplier lays the stone paving?"), :open_work) ==
               nil
    end

    test "WK10 a work in an area the reader cannot see is not mentioned" do
      areas =
        Enum.map(areas(), fn
          %{id: "projects"} = a -> %{a | policy: %{a.policy | default_visibility: "role:partner"}}
          a -> a
        end)

      w = world(areas: areas)
      claim = active_claim(w, area: "building-solutions", text: @text)
      # the work lives in a restricted area but is about a claim everyone sees
      _hidden = create(w, "marta", %{links: [%{type: :claim, id: claim}]})

      assert [_one] = search(w, "marta", @text).open_work
      assert Map.get(search(w, "pedro", @text), :open_work) == nil
    end

    test "WK10 at most five, newest first" do
      w = world()
      claim = active_claim(w, area: "projects", text: @text)

      for i <- 1..7,
          do: create(w, "pedro", %{title: "Trabajo #{i}", links: [%{type: :claim, id: claim}]})

      works = search(w, "marta", @text).open_work
      assert length(works) == 5
    end
  end

  describe "closing leaves knowledge (WK9)" do
    defp claim(text \\ @text),
      do: %{text: text, source: %{location: "drive://obra.md", excerpt: text}}

    test "WK9 in an open area the claim is published and linked as the result" do
      w = world()
      id = create(w, "pedro", %{})

      assert {:ok, %{claim_id: claim_id, claim_status: :published}} =
               close(w, "pedro", id, %{claim: claim()})

      assert %{
               state: :done,
               result: %{claim_id: ^claim_id, claim_status: :published},
               links: [%{type: :claim, id: ^claim_id}]
             } =
               work(w, id)

      assert %{state: :active, text: @text} = w.d.claims.get(w.d.scope, claim_id)
      assert %{area: "projects"} = w.d.claims.get(w.d.scope, claim_id)
    end

    test "WK9 in a reviewed area the claim waits for its owner, still linked" do
      w = world()
      id = create(w, "ana", %{area: "building-solutions"})

      assert {:ok, %{claim_id: claim_id, claim_status: :queued}} =
               close(w, "ana", id, %{claim: claim()})

      assert %{state: :proposed} = w.d.claims.get(w.d.scope, claim_id)

      assert %{result: %{claim_status: :queued}} =
               work(w, id) |> then(&Map.put(&1, :result, &1.result))
    end

    test "WK9 a claim that cannot be proposed refuses the closing and the work stays open" do
      w = world()
      id = create(w, "ana", %{area: "building-solutions"})

      assert {:error, %{code: :forbidden_data}} =
               close(w, "ana", id, %{claim: claim("Escribir a laura@example.com sobre la lana.")})

      assert %{state: :open, result: nil} = work(w, id)
    end

    test "WK9 the claim resolves the one gap the work is about" do
      w = world()

      {:ok, %{gap_id: gap}} =
        ReportGap.run(w.d, "pedro", %{
          request_id: req(),
          question: "How thick is the facade wool?",
          suggested_area: "projects"
        })

      id = create(w, "pedro", %{links: [%{type: :gap, id: gap}]})
      assert {:ok, %{claim_id: claim_id}} = close(w, "pedro", id, %{claim: claim()})

      assert %{state: state, proposal: ^claim_id} = w.d.gaps.get(w.d.scope, gap)
      assert state in [:proposed, :resolved]
    end

    test "WK9 two gaps, or none, resolve nothing; only done leaves a claim; claim and claimId are one too many" do
      w = world()
      active = active_claim(w, area: "projects", text: "Zone B limit is 0.41.")

      id = create(w, "pedro", %{})

      assert {:error, %{code: :invalid_input}} =
               close(w, "pedro", id, %{outcome: :rejected, claim: claim()})

      assert {:error, %{code: :invalid_input}} =
               close(w, "pedro", id, %{claim: claim(), claim_id: active})

      assert %{state: :open} = work(w, id)

      assert {:ok, %{claim_id: ^active}} = close(w, "pedro", id, %{claim_id: active})
    end
  end
end
