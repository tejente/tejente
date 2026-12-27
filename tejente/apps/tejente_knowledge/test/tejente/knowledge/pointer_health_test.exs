defmodule Tejente.Knowledge.PointerHealthTest.DownHandoffs do
  @moduledoc false
  # A handoff store that cannot save, to check that a notice that fails undoes nothing.
  alias Tejente.Knowledge.Test.InMemory.HandoffStore

  defdelegate get(reader, id), to: HandoffStore
  defdelegate get_many(reader, ids), to: HandoffStore
  defdelegate list(reader), to: HandoffStore
  defdelegate list(reader, filter), to: HandoffStore
  def save(_tx, _handoff), do: raise("the handoffs are down")
end

defmodule Tejente.Knowledge.PointerHealthTest do
  @moduledoc """
  PT29–PT35 (SPRINT-026, ADR-063): verifying, broken and stale pointers, what the answers say, the notice to the
  owner, the gap and the two days of the network.
  """
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture, except: [setup: 0, setup: 1, link: 4, link: 5]

  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Entities.Application.{Create, DeclareType}
  alias Tejente.Knowledge.Gaps.Application.ReportGap

  alias Tejente.Knowledge.Pointers.Application.{
    Get,
    Health,
    Link,
    Retire,
    Revise,
    Search,
    Verify
  }

  alias Tejente.Knowledge.PointerHealthTest.DownHandoffs
  alias Tejente.Knowledge.Pointers.Application.Propose, as: ProposePointer
  alias Tejente.Knowledge.Search.Application.GetClaim
  alias Tejente.Knowledge.Shared.Domain.Area
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory.{Clock, Env}

  @system %{mcp: %{name: "erp-mcp"}, tool: "get_client"}

  # the fixture studio plus an area only partners see, so a destination can be narrower than its pointer
  defp world(opts \\ []) do
    secret = %Area{
      id: "secret",
      owner: "role:partner",
      policy: Fixture.policy(level: :open, default_visibility: "role:partner")
    }

    w = Fixture.setup(Keyword.merge([areas: Fixture.areas() ++ [secret]], opts))

    for area <- ~w(projects secret building-solutions) do
      {:ok, _} =
        DeclareType.run(
          w.d,
          Fixture.owner_of(if(area == "secret", do: "projects", else: area)),
          %{
            request_id: req(),
            area: area,
            name: "sistema",
            kind: :system
          }
        )
    end

    Map.merge(w, %{
      erp: entity!(w, "projects", "ERP"),
      hidden: entity!(w, "secret", "Caja negra"),
      claim: active_claim(w, area: "projects", text: "Wool of 8 cm goes in zone B facades.")
    })
  end

  defp entity!(w, area, name) do
    actor = if area == "building-solutions", do: "ana", else: "marta"

    {:ok, %{entity_id: id}} =
      Create.run(w.d, actor, %{request_id: req(), area: area, type: "sistema", name: name})

    id
  end

  defp run!(use_case, w, actor, cmd) do
    {:ok, r} = use_case.run(w.d, actor, Map.put_new(Map.new(cmd), :request_id, req()))
    r
  end

  defp run(use_case, w, actor, cmd),
    do: use_case.run(w.d, actor, Map.put_new(Map.new(cmd), :request_id, req()))

  defp pointer!(w, fields \\ %{}) do
    r =
      run!(
        ProposePointer,
        w,
        "pedro",
        %{area: "projects", name: "ERP clients", description: "Billing", destination: w.erp}
        |> Map.merge(@system)
        |> Map.merge(Map.new(fields))
      )

    owner = Fixture.owner_of(Map.new(fields)[:area] || "projects")

    {:ok, %{results: [%{ok: true}]}} =
      Decide.run(w.d, owner, %{request_id: req(), ids: [r.pointer_id], action: :approve})

    r.pointer_id
  end

  defp broken!(w, id, actor \\ "pedro", reason \\ "The server is gone"),
    do: run!(Verify, w, actor, %{id: id, outcome: :broken, reason: reason})

  defp ok!(w, id, actor \\ "pedro"), do: run!(Verify, w, actor, %{id: id, outcome: :ok})

  defp get!(w, id, actor \\ "marta") do
    {:ok, view} = Get.run(w.d, actor, %{id: id})
    view
  end

  defp health!(w) do
    {:ok, r} = Health.run(w.d)
    r
  end

  defp later(w, days), do: Clock.advance_days(w.env, days)

  defp handoffs(w), do: w.d.handoffs.list(w.d.scope)
  defp gaps(w), do: w.d.gaps.list(w.d.scope, %{})

  defp events(w, type),
    do: Env.db(w.d.scope).events |> Enum.filter(&(&1.type == type))

  defp pointers_of(w, actor, claim) do
    {:ok, view} = GetClaim.run(w.d, actor, %{id: claim})
    view[:pointers]
  end

  describe "verifying (PT29)" do
    test "who writes in the area marks it broken with a reason and then ok; all of it stays in the history" do
      w = world()
      p = pointer!(w)

      assert %{health: :broken, outcome: :broken} = broken!(w, p)

      assert %{health: :broken, broken_reason: "The server is gone", verified_by: "pedro"} =
               get!(w, p)

      assert %{health: :ok, outcome: :ok} = ok!(w, p)
      view = get!(w, p)
      assert view.health == :ok
      assert view.last_verified_at
      refute Map.has_key?(view, :broken_reason)
      refute Map.has_key?(view, :status)

      assert Enum.map(view.history, & &1.kind) |> Enum.take(-2) == [:marked_broken, :verified]
      assert [%{data: data}] = events(w, "PointerBroken")
      refute inspect(data) =~ "server"
      assert [_] = events(w, "PointerVerified")
    end

    test "broken needs a reason, the reason keeps no secrets and only the outcomes exist" do
      w = world()
      p = pointer!(w)

      assert {:error, %{code: :reason_required}} =
               run(Verify, w, "pedro", %{id: p, outcome: :broken})

      assert {:error, %{code: :invalid_input}} =
               run(Verify, w, "pedro", %{id: p, outcome: :maybe})

      assert get!(w, p).health == :ok

      q = pointer!(w, %{name: "Site book", area: "building-solutions", destination: w.erp})

      assert {:error, %{code: :forbidden_data}} =
               run(Verify, w, "pedro", %{id: q, outcome: :broken, reason: "write to a@b.es"})
    end

    test "whoever does not see the area or the destination cannot verify it: not_found" do
      w = world()
      p = pointer!(w)

      hidden =
        run!(
          ProposePointer,
          w,
          "marta",
          Map.merge(
            %{area: "projects", name: "Box", description: "d", destination: w.hidden},
            @system
          )
        ).pointer_id

      {:ok, _} = Decide.run(w.d, "marta", %{request_id: req(), ids: [hidden], action: :approve})

      assert {:error, %{code: :not_found}} =
               run(Verify, w, "pedro", %{id: hidden, outcome: :ok})

      assert {:error, %{code: :unknown_actor}} = run(Verify, w, "nobody", %{id: p, outcome: :ok})
    end

    test "a proposed or retired pointer is not verified, and a repeated requestId changes nothing" do
      w = world()
      p = pointer!(w)
      run!(Verify, w, "pedro", %{id: p, outcome: :broken, reason: "x", request_id: "same"})
      ok!(w, p)
      run!(Verify, w, "pedro", %{id: p, outcome: :broken, reason: "x", request_id: "same"})
      assert get!(w, p).health == :ok

      run!(Retire, w, "marta", %{id: p, reason: "gone"})

      assert {:error, %{code: :invalid_transition}} =
               run(Verify, w, "marta", %{id: p, outcome: :ok})
    end
  end

  describe "what the answers say (PT31)" do
    test "a broken pointer still travels, with status, reason, an instruction not to use it and no way in" do
      w = world()
      p = pointer!(w)
      run!(Link, w, "marta", %{id: p, target: w.claim, use_note: "Read the price."})
      [before] = pointers_of(w, "marta", w.claim)
      refute Map.has_key?(before, :status)

      broken!(w, p)

      assert [seen] = pointers_of(w, "marta", w.claim)
      assert %{status: :broken, broken_reason: "The server is gone"} = seen
      assert seen.instruction =~ "Do not use this pointer"
      assert seen.instruction =~ "role:partner"
      refute Map.has_key?(seen, :instructions)
      refute seen.instruction =~ "erp-mcp"

      {:ok, %{results: results}} =
        Tejente.Knowledge.Search.Application.Search.run(w.d, "marta", %{
          question: "wool zone B facades"
        })

      assert %{pointers: [%{status: :broken}]} = Enum.find(results, &(&1.id == w.claim))

      assert %{status: :broken, instruction: "Do not use" <> _} = read = get!(w, p, "pedro")
      refute Map.has_key?(read, :current)
      refute inspect(read) =~ "erp-mcp"
      # who decides in the area mends it, and the card of the screen shows it
      assert %{current: %{tool: "get_client"}} = get!(w, p, "marta")

      assert {:ok, %{current: %{tool: "get_client"}}} =
               Get.run(w.d, "pedro", %{id: p}, %{card: true})

      {:ok, found} = Search.run(w.d, "marta", %{health: :broken})
      assert [%{id: ^p, health: :broken}] = found.pointers
      {:ok, %{total: 0}} = Search.run(w.d, "marta", %{health: :ok})

      {:ok, %{gap_id: gap}} =
        ReportGap.run(w.d, "pedro", %{
          request_id: req(),
          question: "Where are the prices?",
          suggested_area: "projects"
        })

      {:ok, %{results: [closed]}} =
        Decide.run(w.d, "marta", %{
          request_id: req(),
          ids: [gap],
          action: :close_gap,
          close_reason: :live_data,
          pointer: p
        })

      assert closed.error.code == :pointer_required
    end

    test "a retired broken pointer does not travel" do
      w = world()
      p = pointer!(w)
      run!(Link, w, "marta", %{id: p, target: w.claim, use_note: "n"})
      broken!(w, p)
      run!(Retire, w, "marta", %{id: p, reason: "gone"})
      assert pointers_of(w, "marta", w.claim) == nil
    end
  end

  describe "stale (PT30) and the notice to the owner (PT32)" do
    test "after a year it is stale, says so in the answers and tells the owner once" do
      w = world()
      p = pointer!(w)
      run!(Link, w, "marta", %{id: p, target: w.claim, use_note: "n"})

      later(w, 365)
      assert %{stale: [], notified: []} = health!(w)
      assert get!(w, p).health == :ok

      later(w, 1)
      assert [%{status: :stale} = seen] = pointers_of(w, "marta", w.claim)
      assert seen.instruction =~ "action verify, id #{p}"
      assert seen.instructions.tool == "get_client"

      assert %{stale: [^p], notified: [^p]} = health!(w)
      assert %{stale: [], notified: []} = health!(w)

      assert [handoff] = handoffs(w)
      assert handoff.sender == "system"
      assert handoff.to == "role:partner"
      assert handoff.anchor == %{type: :area, id: "projects"}
      assert [%{text: text}] = handoff.messages
      assert text =~ ~s|"ERP clients" (#{p})|
      assert text =~ "more than 365 days"
      assert [_] = events(w, "PointerStale")

      ok!(w, p)
      assert get!(w, p).health == :ok
      assert %{stale: [], notified: []} = health!(w)
    end

    test "marking it broken tells the owner at once, and marking it again does not" do
      w = world()
      p = pointer!(w)
      broken!(w, p)
      assert [%{messages: [%{text: text}]}] = handoffs(w)
      assert text =~ "marked broken: The server is gone."

      broken!(w, p, "pedro", "Still gone")
      health!(w)
      assert [_] = handoffs(w)

      ok!(w, p)
      later(w, 1)
      broken!(w, p)
      assert [_, _] = handoffs(w)
    end

    test "a notice that fails undoes nothing and is tried again" do
      w = world()
      p = pointer!(w)
      down = %{w | d: %{w.d | handoffs: DownHandoffs}}

      assert %{health: :broken} = broken!(down, p)
      assert get!(w, p).health == :broken
      assert %{failed: [^p], notified: []} = health!(down)
      assert handoffs(w) == []

      assert %{notified: [^p], failed: []} = health!(w)
      assert [_] = handoffs(w)
    end

    test "neither the handoff nor the gap says more than the pointer to whoever does not see the destination" do
      w = world()

      p =
        run!(
          ProposePointer,
          w,
          "marta",
          Map.merge(
            %{area: "projects", name: "Payroll box", description: "d", destination: w.hidden},
            @system
          )
        ).pointer_id

      {:ok, _} = Decide.run(w.d, "marta", %{request_id: req(), ids: [p], action: :approve})
      broken!(w, p, "marta", "the box of salaries is down")
      later(w, 3)
      assert %{gaps: [_]} = health!(w)

      assert [%{question: question, area: "projects"}] = gaps(w)
      refute question =~ "Payroll"
      assert question =~ p

      for event <- Env.db(w.d.scope).events do
        refute inspect(event.data) =~ "salaries"
      end
    end
  end

  describe "the gap (PT33)" do
    test "three days without an answer open one gap in the area; verifying ok closes it" do
      w = world()
      p = pointer!(w)
      broken!(w, p)

      later(w, 2)
      assert %{gaps: []} = health!(w)

      later(w, 1)
      assert %{gaps: [gap]} = health!(w)
      assert %{gaps: []} = health!(w)

      assert [%{id: ^gap, area: "projects", state: :open, question: question}] = gaps(w)
      assert question =~ ~s|data of "ERP clients" reached now?|
      refute question =~ "server"
      assert [_] = handoffs(w)

      assert %{closed_gap: ^gap} = ok!(w, p)
      assert [%{state: :closed, proposal: ^p}] = gaps(w)
      assert [_] = events(w, "GapClosed")
      assert %{gaps: []} = health!(w)
    end

    test "a change of instructions from the owner, or retiring, is an answer: no gap" do
      w = world()
      revised = pointer!(w)
      retired = pointer!(w, %{name: "Other"})
      broken!(w, revised)
      broken!(w, retired)

      run!(Revise, w, "marta", %{id: revised, tool: "get_customer"})
      run!(Retire, w, "marta", %{id: retired, reason: "gone"})

      later(w, 30)
      assert %{gaps: []} = health!(w)
      assert gaps(w) == []
    end

    test "a change from who does not decide in the area is not the owner's answer" do
      w = world()
      p = pointer!(w)
      broken!(w, p)
      run!(Revise, w, "pedro", %{id: p, tool: "get_customer"})
      later(w, 3)
      assert %{gaps: [_]} = health!(w)
    end

    test "a stale pointer that breaks later keeps one gap" do
      w = world()
      p = pointer!(w)
      later(w, 366)
      health!(w)
      later(w, 3)
      assert %{gaps: [gap]} = health!(w)

      broken!(w, p)
      later(w, 10)
      assert %{gaps: []} = health!(w)
      assert [%{id: ^gap}] = gaps(w)
    end
  end

  describe "the days of the network (PT34)" do
    test "other values of the two settings change when it is stale and when the gap opens" do
      w = world(config: %{pointer_freshness_days: 10, pointer_unanswered_days: 1})
      p = pointer!(w)

      later(w, 11)
      assert %{stale: [^p]} = health!(w)
      later(w, 1)
      assert %{gaps: [_]} = health!(w)
    end

    test "giving more days makes a stale pointer ok again and closes its gap" do
      w = world(config: %{pointer_freshness_days: 10, pointer_unanswered_days: 1})
      p = pointer!(w)
      later(w, 11)
      health!(w)
      later(w, 1)
      health!(w)

      longer = %{w | d: %{w.d | config: %{w.d.config | pointer_freshness_days: 100}}}
      health!(longer)

      assert get!(longer, p).health == :ok
      assert [%{state: :closed}] = gaps(w)
    end
  end
end
