defmodule Tejente.Knowledge.PointerLinksDomainTest do
  @moduledoc "PT17, PT20, PT23 (ADR-062): the link, the instruction by kind of destination and retiring, pure."
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Pointers.Domain.{AnswerInstruction, Pointer, PointerLink}

  @at ~U[2026-12-18 10:00:00Z]

  defp active do
    {:ok, p} =
      Pointer.propose(%{
        id: "pointer_1",
        area: "projects",
        name: "ERP",
        description: "Billing",
        destination: "entity_1",
        by: "pedro",
        at: @at
      })

    {:ok, p} = Pointer.approve(p, "marta", @at)
    p
  end

  test "PT17 a link needs a note of at most 1000 characters and names a claim or an entity" do
    assert PointerLink.from_type("claim_1") == {:ok, :claim}
    assert PointerLink.from_type("entity_1") == {:ok, :entity}
    assert {:error, %{code: :invalid_input}} = PointerLink.from_type("work_1")
    assert {:error, %{code: :invalid_input}} = PointerLink.from_type(nil)

    assert {:ok, %{use_note: "Divide by beds."}} =
             PointerLink.build("pointer_1", :claim, "claim_1", "  Divide by beds. ")

    assert {:error, %{code: :invalid_input}} = PointerLink.build("p", :claim, "c", " ")

    assert {:error, %{code: :invalid_input}} =
             PointerLink.build("p", :claim, "c", String.duplicate("a", 1001))
  end

  test "PT20 the instruction says the way of each kind of destination, never the value" do
    build = fn profile, destination, instructions ->
      AnswerInstruction.build(profile, destination, instructions)
    end

    system =
      build.(:system, %{name: "ERP"}, %{
        mcp: %{name: "erp-mcp", source: "catalog"},
        tool: "get_client",
        params: %{"id" => "7"},
        skill: %{area: "projects", name: "erp-read", channel: :stable}
      })

    assert system =~ "tool `get_client` of the MCP erp-mcp (get it from catalog)"
    assert system =~ "with id=7"
    assert system =~ "skill projects/erp-read"

    member = build.(:member, %{name: "Laura", member_id: "pedro"}, %{})
    assert member =~ "send a handoff to pedro"

    external =
      build.(:external_person, %{name: "Gestor"}, %{
        contact: "gestor@example.com",
        skill: %{area: "projects", name: "mail", channel: :stable}
      })

    assert external =~ "gestor@example.com"
    assert external =~ "skill projects/mail"

    assert build.(:custody, %{name: "Plano", document_id: "document_1"}, %{}) =~
             "custody tool: action get, id document_1"

    document =
      build.(:external_document, %{name: "Plano"}, %{
        skill: %{area: "projects", name: "drive", channel: :beta}
      })

    assert document =~ "external document Plano"
    assert document =~ "skill projects/drive (channel beta)"

    for text <- [system, member, external, document],
        do: assert(text =~ "Live data: the claim is the criterion, not the value.")
  end

  test "PT23 only an active pointer is retired, with a reason, keeping what was unlinked" do
    unlinked = [%{type: :claim, id: "claim_1"}]

    assert {:error, %{code: :reason_required}} =
             Pointer.retire(active(), "marta", @at, " ", unlinked)

    assert {:ok, %{state: :retired, reason: "Replaced"} = retired} =
             Pointer.retire(active(), "marta", @at, "Replaced", unlinked)

    assert %{kind: :retired, detail: %{unlinked: ^unlinked}} = List.last(retired.history)

    assert {:error, %{code: :invalid_transition}} =
             Pointer.retire(retired, "marta", @at, "Again", [])
  end
end
