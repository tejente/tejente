defmodule Tejente.Knowledge.Simulation.AuditTest do
  @moduledoc """
  Escenarios 7 y 10 del plan de simulación: el duplicado que `propose dryRun`
  señala antes de escribir, y la auditoría — enumerar por área y estado, y leer
  un pointer a visual-kb como dato vivo (con su `instruction`), nunca como texto.
  """
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.SimulationFixture

  alias Tejente.Knowledge.Claims.Application.Propose
  alias Tejente.Knowledge.Search.Application.{GetClaim, ListClaims}

  describe "escenario 7 — duplicados" do
    test "propose dryRun señala el duplicado y los parecidos antes de escribir" do
      w = setup()

      criterio =
        active_claim(w, area: "estudio", text: "Criterio de aparcamiento: 1 plaza por vivienda.")

      {:ok, dry} =
        Propose.run(
          w.d,
          "arquitecta_proyectos",
          cmd(%{
            area: "estudio",
            text: "Criterio de aparcamiento: 1 plaza por vivienda.",
            dry_run: true
          })
        )

      assert %{status: :dry_run_ok, possible_duplicate: %{id: ^criterio}} = dry
      assert Enum.any?(dry.similar || [], &(&1.id == criterio))
    end
  end

  describe "escenario 10 — auditoría y pointer" do
    test "list_claims enumera por área y estado, y un pointer devuelve su instruction" do
      w = setup()

      _ = active_claim(w, area: "proyectos", text: "El proyecto A está en licitación.")
      _ = active_claim(w, area: "detalles", text: "Detalle de carpintería exterior D-12.")

      # Auditoría: enumerar las claims activas de un área.
      assert {:ok, %{claims: claims, total: 1}} =
               ListClaims.run(w.d, "arquitecta_proyectos", %{area: "proyectos", states: [:active]})

      assert [%{area: "proyectos"}] = claims

      # Un pointer a visual-kb es dato vivo: devuelve instruction, no se copia como texto.
      pointer =
        active_claim(w,
          area: "detalles",
          type: :pointer,
          pointer: %{system: "visual-kb", locator: "canvas:detalle-cubierta-004"},
          text: "El detalle de cubierta invertida está en visual-kb."
        )

      assert {:ok, %{instruction: instruction}} = GetClaim.run(w.d, "becario", %{id: pointer})
      assert instruction =~ "visual-kb"
      assert instruction =~ "canvas:detalle-cubierta-004"
    end
  end
end
