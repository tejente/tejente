defmodule Tejente.Knowledge.PointerLinksTest do
  @moduledoc """
  PT17–PT27 (SPRINT-025, ADR-062): claims and entities linked to pointers, what `search`, `get_claim` and the card
  of an entity answer with them, retiring, `close_gap` and no new claim of type `pointer`.
  """
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture, except: [setup: 0, setup: 1, link: 4, link: 5]

  alias Tejente.Knowledge.Claims.Application.{Decide, Propose}
  alias Tejente.Knowledge.Entities.Application.{Create, DeclareType, Merge}
  alias Tejente.Knowledge.Entities.Application.Get, as: EntityGet
  alias Tejente.Knowledge.Gaps.Application.ReportGap
  alias Tejente.Knowledge.Pointers.Application.{Get, Link, Retire, Revise, Unlink, Update}
  alias Tejente.Knowledge.Pointers.Application.Propose, as: ProposePointer
  alias Tejente.Knowledge.Search.Application.{GetClaim, Search}
  alias Tejente.Knowledge.Shared.Domain.Area
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory.Env

  @system %{mcp: %{name: "erp-mcp"}, tool: "get_client"}

  # the fixture studio plus an area only partners see
  defp world do
    secret = %Area{
      id: "secret",
      owner: "role:partner",
      policy: Fixture.policy(level: :open, default_visibility: "role:partner")
    }

    w = Fixture.setup(areas: Fixture.areas() ++ [secret])

    for {area, name, kind} <- [
          {"projects", "sistema", :system},
          {"projects", "persona", :person},
          {"projects", "documento", :document},
          {"secret", "sistema", :system}
        ] do
      {:ok, _} =
        DeclareType.run(w.d, "marta", %{request_id: req(), area: area, name: name, kind: kind})
    end

    Map.merge(w, %{
      erp: entity!(w, %{type: "sistema", name: "ERP"}),
      hidden: entity!(w, %{area: "secret", type: "sistema", name: "Caja negra"}),
      wool: active_claim(w, area: "projects", text: "Wool of 8 cm goes in zone B facades."),
      beds: active_claim(w, area: "projects", text: "Divide the square metres by the beds.")
    })
  end

  defp entity!(w, fields) do
    {:ok, %{entity_id: id}} =
      Create.run(
        w.d,
        "marta",
        Map.merge(%{request_id: req(), area: "projects"}, Map.new(fields))
      )

    id
  end

  defp run!(use_case, w, actor, cmd) do
    {:ok, r} = use_case.run(w.d, actor, Map.put_new(Map.new(cmd), :request_id, req()))
    r
  end

  defp decide(w, ids, action, extra \\ %{}) do
    {:ok, %{results: results}} =
      Decide.run(w.d, "marta", Map.merge(%{request_id: req(), ids: ids, action: action}, extra))

    results
  end

  # a pointer proposed by pedro (or by `actor`) and approved by marta
  defp pointer!(w, fields \\ %{}, actor \\ "pedro") do
    r =
      run!(
        ProposePointer,
        w,
        actor,
        %{area: "projects", name: "ERP clients", description: "Billing", destination: w.erp}
        |> Map.merge(@system)
        |> Map.merge(Map.new(fields))
      )

    assert [%{ok: true}] = decide(w, [r.pointer_id], :approve)
    r.pointer_id
  end

  defp link!(w, pointer, target, note, actor \\ "marta"),
    do: run!(Link, w, actor, %{id: pointer, target: target, use_note: note})

  defp link(w, actor, pointer, target),
    do: Link.run(w.d, actor, %{request_id: req(), id: pointer, target: target, use_note: "n"})

  defp pointers_of(w, actor, claim) do
    {:ok, view} = GetClaim.run(w.d, actor, %{id: claim})
    view[:pointers]
  end

  defp searched(w, actor, question, claim) do
    {:ok, r} = Search.run(w.d, actor, %{question: question})
    Enum.find(r.results, &(&1.id == claim))
  end

  defp card(w, actor, id) do
    {:ok, c} = EntityGet.run(w.d, actor, %{id: id})
    c.pointers
  end

  describe "linking and answering (PT17–PT21)" do
    test "PT17 the same pointer answers two claims, each with its own note; linking again changes it" do
      w = world()
      p = pointer!(w)
      assert %{created: true, updated: false} = link!(w, p, w.wool, "Read the wool price.")
      link!(w, p, w.beds, "Leave out those before 2020.")

      for {claim, question, note} <- [
            {w.wool, "wool zone B facades", "Read the wool price."},
            {w.beds, "square metres by beds", "Leave out those before 2020."}
          ] do
        assert %{pointers: [%{id: ^p, use_note: ^note, kind: :system} = pointer]} =
                 searched(w, "pedro", question, claim)

        assert pointer.destination == %{id: w.erp, name: "ERP", type: "sistema"}
        assert pointer.instructions.tool == "get_client"
        assert pointer.instruction =~ "tool `get_client` of the MCP erp-mcp"
        assert [%{id: ^p, use_note: ^note}] = pointers_of(w, "pedro", claim)
      end

      assert %{created: false, updated: true} = link!(w, p, w.wool, "New note.")
      assert [%{use_note: "New note."}] = pointers_of(w, "pedro", w.wool)
      assert %{created: false, updated: false} = link!(w, p, w.wool, "New note.")
      assert length(Env.db(w.d.scope).pointer_links) == 2
    end

    test "PT21 a change of description or of the approved instructions is seen in both; a pending one is not" do
      w = world()
      p = pointer!(w)
      link!(w, p, w.wool, "a")
      link!(w, p, w.beds, "b")
      run!(Update, w, "marta", %{id: p, description: "Billing and credit"})
      %{revision_id: rev} = run!(Revise, w, "pedro", %{id: p, tool: "get_customer"})

      for claim <- [w.wool, w.beds] do
        assert [%{description: "Billing and credit", instructions: %{tool: "get_client"}}] =
                 pointers_of(w, "marta", claim)
      end

      assert [%{ok: true}] = decide(w, [rev], :approve)

      for claim <- [w.wool, w.beds] do
        assert [%{instructions: %{tool: "get_customer"}}] = pointers_of(w, "pedro", claim)
      end
    end

    test "PT20 only linked claims carry pointers, at most 5, and unlinking takes it away" do
      w = world()
      assert pointers_of(w, "pedro", w.wool) == nil
      refute Map.has_key?(searched(w, "pedro", "wool zone B facades", w.wool), :pointers)

      ids =
        for n <- 1..6 do
          p = pointer!(w, %{name: "P#{n}"})
          link!(w, p, w.wool, "note #{n}")
          p
        end

      assert Enum.map(pointers_of(w, "pedro", w.wool), & &1.id) == Enum.take(ids, 5)

      first = hd(ids)
      assert %{removed: true} = run!(Unlink, w, "marta", %{id: first, target: w.wool})
      assert %{removed: false} = run!(Unlink, w, "marta", %{id: first, target: w.wool})
      assert Enum.map(pointers_of(w, "pedro", w.wool), & &1.id) == tl(ids)
    end

    test "PT18 whoever does not see the destination sees no pointer and cannot tell it exists" do
      w = world()
      p = pointer!(w, %{destination: w.hidden}, "marta")
      link!(w, p, w.wool, "secret way")

      assert [%{id: ^p}] = pointers_of(w, "marta", w.wool)
      assert pointers_of(w, "pedro", w.wool) == nil
      refute Map.has_key?(searched(w, "pedro", "wool zone B facades", w.wool), :pointers)

      # linking and unlinking answer as for a pointer that is not there
      assert {:error, %{code: :not_found}} = link(w, "pedro", p, w.beds)

      assert {:error, %{code: :not_found}} =
               Unlink.run(w.d, "pedro", %{request_id: req(), id: p, target: w.wool})
    end

    test "PT18 only an active pointer is linked, to a claim or entity the actor sees" do
      w = world()
      p = pointer!(w)

      secret =
        active_claim(w, area: "projects", text: "Partners only.", visibility: "role:partner")

      assert {:error, %{code: :not_found}} = link(w, "pedro", p, secret)
      assert {:error, %{code: :not_found}} = link(w, "pedro", p, "claim_nope")
      assert {:error, %{code: :not_found}} = link(w, "pedro", p, w.hidden)
      assert {:error, %{code: :invalid_input}} = link(w, "pedro", p, "work_1")

      %{pointer_id: proposed} =
        run!(
          ProposePointer,
          w,
          "pedro",
          Map.merge(@system, %{area: "projects", name: "x", description: "y", destination: w.erp})
        )

      assert {:error, %{code: :invalid_transition}} = link(w, "pedro", proposed, w.wool)
    end
  end

  describe "only the owner links (PT17, PT18)" do
    test "PT18 who sees pointer and claim and is not the owner is forbidden to link, change a note or unlink" do
      w = world()
      p = pointer!(w)

      assert {:error, %{code: :forbidden}} = link(w, "pedro", p, w.wool)
      link!(w, p, w.wool, "Owner's note.")
      assert {:error, %{code: :forbidden}} = link(w, "pedro", p, w.wool)

      assert {:error, %{code: :forbidden}} =
               Unlink.run(w.d, "pedro", %{request_id: req(), id: p, target: w.wool})

      assert [%{use_note: "Owner's note."}] = pointers_of(w, "pedro", w.wool)
    end

    test "PT18 a delegate with approve links and unlinks" do
      areas =
        for %Area{id: "projects"} = area <- Fixture.areas() do
          %{area | policy: %{area.policy | delegations: [%{to: "pedro", actions: ["approve"]}]}}
        end

      w = Fixture.setup(areas: areas)

      {:ok, _} =
        DeclareType.run(w.d, "marta", %{
          request_id: req(),
          area: "projects",
          name: "sistema",
          kind: :system
        })

      w =
        Map.merge(w, %{
          erp: entity!(w, %{type: "sistema", name: "ERP"}),
          wool: active_claim(w, area: "projects", text: "Wool goes in zone B.")
        })

      p = pointer!(w)
      assert %{created: true} = link!(w, p, w.wool, "n", "pedro")
      assert %{removed: true} = run!(Unlink, w, "pedro", %{id: p, target: w.wool})
    end
  end

  describe "the instruction by destination (PT20)" do
    test "PT20 a member, an external person and an external document each get their way" do
      w = world()

      member =
        entity!(w, %{type: "persona", name: "Laura", person_kind: :member, member_id: "pedro"})

      external = entity!(w, %{type: "persona", name: "Gestor", person_kind: :external})
      doc = entity!(w, %{type: "documento", name: "Plano", document_kind: :external})

      for {destination, fields, expected} <- [
            {member, %{}, "send a handoff to pedro"},
            {external, %{contact: "gestor@example.com", procedure: "Write to them."},
             "contact them at gestor@example.com"},
            {doc, %{procedure: "Open the drive."}, "external document Plano"}
          ] do
        claim = active_claim(w, area: "projects", text: "About #{destination}.")

        %{pointer_id: p} =
          run!(
            ProposePointer,
            w,
            "pedro",
            Map.merge(fields, %{
              area: "projects",
              name: "n",
              description: "d",
              destination: destination
            })
          )

        assert [%{ok: true}] = decide(w, [p], :approve)
        link!(w, p, claim, "note")

        assert [%{instruction: instruction}] = pointers_of(w, "pedro", claim)
        assert instruction =~ expected
      end
    end
  end

  describe "the card of an entity (PT22)" do
    test "PT22 lists what it is linked to and what has it as destination, and survives a merge" do
      w = world()
      other = entity!(w, %{type: "sistema", name: "CRM"})
      own = pointer!(w)
      linked = pointer!(w, %{name: "Payments", destination: other})
      link!(w, linked, w.erp, "Its invoices.")
      link!(w, own, w.erp, "Itself.")

      assert [
               %{id: ^linked, use_note: "Its invoices.", relations: [:linked]},
               %{id: ^own, use_note: "Itself.", relations: [:linked, :destination]}
             ] = card(w, "pedro", w.erp)

      assert [%{id: ^linked, relations: [:destination]}] = card(w, "pedro", other)

      survivor = entity!(w, %{type: "sistema", name: "ERP nuevo"})

      {:ok, _} =
        Merge.run(w.d, "marta", %{request_id: req(), from: w.erp, into: survivor, reason: "same"})

      assert [%{id: ^linked}, %{id: ^own, destination: %{id: ^survivor}}] =
               card(w, "pedro", survivor)
    end
  end

  describe "retiring (PT23)" do
    test "PT23 only the owner retires; it leaves every answer, its links go and the history keeps them" do
      w = world()
      p = pointer!(w)
      link!(w, p, w.wool, "a")
      link!(w, p, w.erp, "b")

      assert {:error, %{code: :forbidden}} =
               Retire.run(w.d, "pedro", %{request_id: req(), id: p, reason: "no"})

      assert {:error, %{code: :reason_required}} =
               Retire.run(w.d, "marta", %{request_id: req(), id: p, reason: ""})

      cmd = %{request_id: req(), id: p, reason: "Replaced"}
      assert {:ok, %{state: :retired, unlinked: 2} = result} = Retire.run(w.d, "marta", cmd)
      assert {:ok, ^result} = Retire.run(w.d, "marta", cmd)

      assert Env.db(w.d.scope).pointer_links == []
      assert pointers_of(w, "marta", w.wool) == nil
      assert card(w, "marta", w.erp) == []

      {:ok, seen} = Get.run(w.d, "marta", %{id: p})

      assert %{kind: :retired, reason: "Replaced", detail: %{unlinked: unlinked}} =
               List.last(seen.history)

      assert Enum.sort(unlinked) ==
               Enum.sort([%{type: :claim, id: w.wool}, %{type: :entity, id: w.erp}])

      assert {:error, %{code: :invalid_transition}} = link(w, "marta", p, w.wool)

      assert Enum.any?(Env.db(w.d.scope).events, &(&1.type == "PointerRetired"))
    end

    test "PT25 events and history say nothing of an instruction or of what the reader cannot see" do
      w = world()
      p = pointer!(w)

      secret =
        active_claim(w, area: "projects", text: "Partners only.", visibility: "role:partner")

      link!(w, p, secret, "note")

      for event <- Env.db(w.d.scope).events, event.type == "PointerLinked" do
        assert Map.keys(event.data) -- [:type, :target, :human] == []
      end

      {:ok, mine} = Get.run(w.d, "pedro", %{id: p})
      refute Enum.any?(mine.history, &(&1.kind == :linked))
      {:ok, owner} = Get.run(w.d, "marta", %{id: p})
      assert Enum.any?(owner.history, &(&1.kind == :linked))
    end
  end

  describe "the old claim type (PT26) and close_gap (PT27)" do
    test "PT26 propose refuses a new pointer claim and points at the tool; old ones keep answering" do
      w = world()
      pointer = %{system: "sap", locator: "FI-23"}

      for fields <- [%{type: :pointer, pointer: pointer}, %{claim_type: :pointer}] do
        {:ok, r} =
          Propose.run(w.d, "marta", cmd(Map.merge(%{area: "projects", text: "x"}, fields)))

        assert %{status: :rejected, violations: violations} = r
        assert Enum.any?(violations, &(&1.code == :pointer_deprecated))
        assert Enum.any?(violations, &(&1.message =~ "pointer tool"))
      end

      old =
        active_claim(w,
          area: "projects",
          type: :pointer,
          pointer: pointer,
          text: "Invoicing is in FI-23."
        )

      assert %{instruction: instruction} = searched(w, "pedro", "Invoicing is in FI-23", old)
      assert instruction =~ "Read FI-23 in sap"
    end

    test "PT27 live_data takes an active pointer, and refuses a missing, waiting or retired one" do
      w = world()

      {:ok, %{gap_id: gap}} =
        ReportGap.run(w.d, "pedro", %{
          request_id: req(),
          question: "What did we bill today?",
          suggested_area: "projects"
        })

      close = fn pointer ->
        [result] = decide(w, [gap], :close_gap, %{close_reason: :live_data, pointer: pointer})
        result
      end

      %{pointer_id: waiting} =
        run!(
          ProposePointer,
          w,
          "pedro",
          Map.merge(@system, %{area: "projects", name: "x", description: "y", destination: w.erp})
        )

      retired = pointer!(w)
      run!(Retire, w, "marta", %{id: retired, reason: "old"})

      for bad <- ["pointer_nope", waiting, retired] do
        assert %{ok: false, error: %{code: :pointer_required}} = close.(bad)
      end

      assert %{ok: true} = close.(pointer!(w))
    end
  end
end
