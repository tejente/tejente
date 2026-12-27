defmodule TejenteWeb.Diagrams.SheetTest do
  use ExUnit.Case, async: true

  alias TejenteWeb.Diagrams.{CaseSheet, WorkflowSheet}
  alias TejenteWeb.Test.DiagramFixtures, as: F

  # the words drawn, one line per <text>
  defp words(%{svg: svg}) do
    ~r|<text[^>]*>(.*?)</text>|s
    |> Regex.scan(svg, capture: :all_but_first)
    |> Enum.map_join("\n", &hd/1)
  end

  defp spanish(fun), do: Gettext.with_locale(TejenteWeb.Gettext, "es", fun)

  test "DG3 each phase carries its name, its responsible and what it needs to close" do
    text = words(WorkflowSheet.svg(F.branched(), F.opts()))

    assert text =~ "Offer to a client"
    assert text =~ "offers · template v2 · 5 phases"
    assert text =~ "Generated on 2026-12-20"

    for phase <- F.branched().phases do
      assert text =~ phase.name
      assert text =~ phase.closes
    end

    assert text =~ "Responsible: agent of Pedro Soler"
    assert text =~ "Responsible: Sales lead"
    assert text =~ "Responsible: Ana Ruiz"
    assert text =~ "To close: A draft of the offer"
    assert text =~ "Expected time: 3 days"
    assert text =~ "Needs approval"
  end

  test "DG3 the branches, the blocked exit, the handoff and the return are drawn and said" do
    sheet = WorkflowSheet.svg(F.branched(), F.opts())
    text = words(sheet)

    assert text =~ "yes: go to 4. Send"
    assert text =~ "no: go to 3. Rework"
    assert text =~ "Blocked: back to 2. Review"
    assert text =~ "Blocked: handoff to Marta Vidal"
    assert sheet.svg =~ ~s|data-edge="advance"|
    assert sheet.svg =~ ~s|data-edge="blocked"|
    assert sheet.svg =~ ~s|data-edge="handoff"|
    assert sheet.svg =~ "stroke-dasharray"
    assert text =~ ~r/^blocked$/m
    assert text =~ "End"
    # teal is never the colour of small text
    refute sheet.svg =~ ~r/<text[^>]*fill="#17979a"/
  end

  test "DG4 a running case shows where it stands, who did each phase and how long it took" do
    sheet = CaseSheet.svg(F.running_case(), F.opts())
    text = words(sheet)

    assert text =~ "Acme offer"
    assert text =~ "offers · template v2 · 5 phases"
    assert text =~ "Case of Offer to a client"
    assert text =~ "Waits for Sales lead"
    assert text =~ "Closed by Pedro Soler after 2 d"
    assert text =~ "Visit 1: closed by Ana Ruiz after 2 h · answer: no"
    assert text =~ "Approved by Ana Ruiz"
    assert text =~ "Blocked, closed by Ana Ruiz after 10 min"
    assert text =~ "Visit 2: in progress with Marta Vidal, 1 d so far"
    assert text =~ "Late"
    assert text =~ "Not reached"
    assert sheet.svg =~ ~s|data-current="Review"|
    assert length(Regex.scan(~r/data-current=/, sheet.svg)) == 1

    assert text =~ "Attachments"
    assert text =~ "Document: Acme price list.pdf"
    assert text =~ "Claim: Offers are valid for thirty days."
    assert text =~ "Pointer: title not shown to this key"
  end

  test "WF55 the steps of a phase the version no longer has are drawn, with its name" do
    view = F.running_case()

    steps =
      Enum.map(view.steps, fn
        %{phase: "Rework"} = step -> %{step | phase: "Old rework"}
        step -> step
      end)

    text = words(CaseSheet.svg(%{view | steps: steps}, F.opts()))

    assert text =~ "Phases no longer in this version"
    assert text =~ "Old rework"
    assert text =~ "Blocked, closed by Ana Ruiz after 10 min"
    refute words(CaseSheet.svg(view, F.opts())) =~ "Phases no longer in this version"
  end

  test "DG4 a stalled, a blocked and a finished case say so with a symbol and a word" do
    base = F.running_case()

    stalled =
      Map.merge(base, %{stalled: %{phase: "Send", reason: "nobody holds it"}, phase: "Review"})

    text = words(CaseSheet.svg(stalled, F.opts()))
    assert text =~ "Stalled: nobody holds it"
    refute CaseSheet.svg(stalled, F.opts()).svg =~ "data-current"

    text = words(CaseSheet.svg(Map.put(base, :blocked, true), F.opts()))
    assert text =~ "Blocked"

    done = Map.merge(base, %{state: :done, delayed: nil, waits_for: nil})
    sheet = CaseSheet.svg(done, F.opts())
    assert words(sheet) =~ "Done"
    refute sheet.svg =~ "data-current"

    cancelled = Map.merge(done, %{state: :cancelled, reason: "No longer wanted"})
    assert words(CaseSheet.svg(cancelled, F.opts())) =~ "Cancelled: No longer wanted"
  end

  test "DG11 the labels are in the language asked; what people wrote is not translated" do
    text = spanish(fn -> words(WorkflowSheet.svg(F.branched(), F.opts())) end)
    assert text =~ "Responsable: agente de Pedro Soler"
    assert text =~ "Para cerrar: A draft of the offer"
    assert text =~ "plantilla v2 · 5 fases"
    assert text =~ "Generado el 20/12/2026"
    assert text =~ "sí: ir a 4. Send"
    refute text =~ "Responsible"

    text = spanish(fn -> words(CaseSheet.svg(F.running_case(), F.opts())) end)
    assert text =~ "Caso de Offer to a client"
    assert text =~ "Cerrada por Pedro Soler en 2 d"
    assert text =~ "Adjuntos"
  end
end
