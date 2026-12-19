defmodule Tejente.Knowledge.Shared.Application.SuggestLinksTest do
  @moduledoc """
  `SuggestLinks` has no prompt fixture: it asks which of a
  segment's claims rely on, use or apply another claim, always from the new claim (L2). The
  parser never trusts the model (IN14).
  """
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Shared.Application.Prompts.SuggestLinks

  @input %{
    claims: [
      %{id: "n0", text: "Ventilated facades in zone B use 8 cm mineral wool."},
      %{id: "n1", text: "The wool is fixed with stainless steel anchors."}
    ],
    targets: [%{id: "claim_7", text: "CTE DB-HE: maximum transmittance in zone B is 0.41."}]
  }

  defp link(from, to, type \\ "uses", confidence \\ 0.9, reason \\ "The text says so."),
    do: %{
      "from" => from,
      "to" => to,
      "type" => type,
      "confidence" => confidence,
      "reason" => reason
    }

  defp parse(links), do: SuggestLinks.parse(%{"links" => links}, @input)

  test "IN13 the prompt names the three types, the direction and lists claims and targets" do
    system = SuggestLinks.system()
    for type <- ~w(depends_on uses applies), do: assert(system =~ type)
    assert system =~ "from the new claim"

    prompt = SuggestLinks.prompt(@input)
    assert prompt =~ "n0: Ventilated facades"
    assert prompt =~ "claim_7: CTE DB-HE"
    assert SuggestLinks.version() == "suggest-links/1"
  end

  test "IN13 a valid answer is grouped by the claim the link leaves" do
    assert parse([link("n0", "claim_7"), link("n1", "n0", "depends_on", 0.8)]) == %{
             "n0" => [%{to: "claim_7", type: :uses, confidence: 0.9, reason: "The text says so."}],
             "n1" => [
               %{to: "n0", type: :depends_on, confidence: 0.8, reason: "The text says so."}
             ]
           }
  end

  test "IN14 an unknown id, a link to itself, a bad type or a bad confidence is dropped" do
    out =
      parse([
        link("n9", "claim_7"),
        link("n0", "claim_404"),
        link("n0", "n0"),
        link("claim_7", "n0"),
        link("n0", "claim_7", "translates"),
        link("n0", "claim_7", "uses", 1.5),
        link("n0", "claim_7", "uses", "high"),
        link("n1", "claim_7", "applies", 0.75)
      ])

    assert out == %{
             "n1" => [
               %{to: "claim_7", type: :applies, confidence: 0.75, reason: "The text says so."}
             ]
           }
  end

  test "IN14 a reason with the tail of the model's JSON (a remnant) drops the link (ADR-050)" do
    assert parse([link("n0", "claim_7", "uses", 0.9, ~s(ok", "tags": ["x"]))]) == nil
  end

  test "IN14 an empty or over-long reason drops the link" do
    assert parse([link("n0", "claim_7", "uses", 0.9, "  ")]) == nil
    assert parse([link("n0", "claim_7", "uses", 0.9, String.duplicate("a", 201))]) == nil
  end

  test "IN13 the same pair is kept once, with its most confident type" do
    out = parse([link("n0", "claim_7", "uses", 0.7), link("n0", "claim_7", "applies", 0.95)])
    assert %{"n0" => [%{type: :applies, confidence: 0.95}]} = out
  end

  test "IN13 two claims of the same import never depend on each other in both directions" do
    out = parse([link("n0", "n1", "depends_on", 0.9), link("n1", "n0", "depends_on", 0.8)])

    assert out == %{
             "n0" => [
               %{to: "n1", type: :depends_on, confidence: 0.9, reason: "The text says so."}
             ]
           }
  end

  test "IN14 anything that is not the expected shape gives nil, never an error" do
    assert SuggestLinks.parse(nil, @input) == nil
    assert SuggestLinks.parse(%{"links" => "none"}, @input) == nil
    assert SuggestLinks.parse(%{"links" => []}, @input) == nil
    assert SuggestLinks.parse(%{"links" => [1, nil, "x", %{}]}, @input) == nil
  end
end
