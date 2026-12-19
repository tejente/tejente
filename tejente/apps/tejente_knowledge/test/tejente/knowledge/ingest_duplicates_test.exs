defmodule Tejente.Knowledge.IngestDuplicatesTest do
  # Guards for ADR-028: a text that only differs in its figures or negations is not a duplicate.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture, only: [active_claim: 2, db: 1, req: 0]

  alias Tejente.Knowledge.Ingest.Application.{Ingest, RunImports}
  alias Tejente.Knowledge.Shared.Domain.{Facts, TargetKind}
  alias Tejente.Knowledge.Test.InMemory.OMap

  @before "The studio pays the invoices of every approved supplier of materials at 60 days."

  defp importing(text) do
    # the test embedder scores near copies lower than a real model
    w = Tejente.Knowledge.Test.Fixture.setup(config: [duplicate_threshold: 0.8])
    claim_id = active_claim(w, area: "building-solutions", text: @before)

    {:ok, _} =
      Ingest.run(w.d, "ana", %{
        request_id: req(),
        area: "building-solutions",
        mode: :pre_extracted,
        source: %{location: "drive://payments.md"},
        claims: [%{text: text, excerpt: text, excerpt_fingerprint: TargetKind.fingerprint(text)}]
      })

    {:ok, _} = RunImports.run(w.d)
    proposed = db(w).claims |> OMap.values() |> Enum.filter(&(&1.state == :proposed))
    counts = (db(w).imports |> OMap.values() |> hd()).counts
    %{claim_id: claim_id, proposed: proposed, counts: counts}
  end

  defp proposes_a_change(text) do
    %{claim_id: claim_id, proposed: proposed, counts: counts} = importing(text)
    assert [%{kind: :change, about: ^claim_id, text: ^text}] = proposed
    assert %{duplicates: 0, updates: 1} = counts
  end

  describe "reconciling an import" do
    test "IN2 skips the same statement" do
      %{proposed: proposed, counts: counts} = importing(String.upcase(@before))
      assert proposed == []
      assert %{duplicates: 1} = counts
    end

    test "IN2 proposes a change when a figure differs" do
      proposes_a_change(String.replace(@before, "60", "30", global: false))
    end

    test "IN2 proposes a change when a negation differs" do
      proposes_a_change(String.replace(@before, "pays", "never pays", global: false))
    end
  end

  describe "same facts" do
    test "IN2 reads decimal commas and points alike, and ignores wording" do
      assert Facts.same?("El límite es 0,41 en zona B.", "Zona B: límite 0.41")
      refute Facts.same?("Se usan 8 cm de lana.", "Se usan 10 cm de lana.")
      refute Facts.same?("No se admite EPDM.", "Se admite EPDM.")
      assert Facts.same?("Nota sobre normas.", "Sobre las normas, una nota.")
    end
  end
end
