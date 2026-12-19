defmodule Tejente.Knowledge.Simulation.ReviewTest do
  @moduledoc """
  Escenarios 1, 2 y 8 del plan de simulación: el becario recién llegado, la
  cola de revisión (nada se publica sin que dirección lo apruebe) y el gap real
  que un dueño asigna y cierra.
  """
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.SimulationFixture

  alias Tejente.Knowledge.Claims.Application.{Decide, Propose}
  alias Tejente.Knowledge.Gaps.Application.{ReportGap, UpdateGap}
  alias Tejente.Knowledge.Search.Application.Search
  alias Tejente.Knowledge.Subscriptions.Application.ListAreas

  describe "escenario 1 — el becario recién llegado" do
    test "ve solo las áreas internas del estudio, no presupuestos ni finanzas ni personas" do
      w = setup()

      assert {:ok, areas} = ListAreas.run(w.d, "becario")
      assert Enum.map(areas, & &1.id) == ["detalles", "estudio", "normativa", "proyectos"]
    end

    test "una pregunta sin respuesta queda como gap, no como invención" do
      w = setup()

      {:ok, search} =
        Search.run(w.d, "becario", %{question: "¿cómo se nombra un plano de planta?"})

      # En un mundo sin documentación la red dice que no sabe: el agente reporta gap, no inventa.
      assert search.outcome in [:none, :weak]

      # La búsqueda ya dejó el hueco (GP1): reportarlo lo promueve a un gap abierto.
      assert {:ok, %{gap_id: gap_id, is_new: false, promoted: true}} =
               ReportGap.run(w.d, "becario", %{
                 request_id: req(),
                 question: "¿cómo se nombra un plano de planta?"
               })

      assert gap(w, gap_id).state == :open
    end
  end

  describe "escenario 2 — descuento no aprobado" do
    test "una propuesta por debajo del mínimo queda en revisión y dirección la rechaza" do
      w = setup()

      {:ok, r} =
        Propose.run(
          w.d,
          "tecnica_presupuestos",
          cmd(%{
            area: "presupuestos",
            text: "Honorarios del cliente G-2: 8% del PEM (por debajo del mínimo del 10%)."
          })
        )

      assert %{status: :queued, queued_for: "role:direccion", claim_id: prop} = r
      assert claim(w, prop).state == :proposed

      {:ok, res} =
        Decide.run(w.d, "socia_directora", %{
          request_id: req(),
          ids: [prop],
          action: :reject,
          reason: "Por debajo del mínimo colegial"
        })

      assert [%{ok: true}] = res.results
      assert claim(w, prop).state == :rejected

      # La autora recibe la notificación de rechazo.
      assert delivered(w, "tecnica_presupuestos") != []
    end
  end

  describe "escenario 8 — gap real" do
    test "un gap sin dueño se asigna al socio técnico y se cierra al decidir" do
      w = setup()

      assert {:ok, %{gap_id: gap_id, is_new: true} = reported} =
               ReportGap.run(w.d, "arquitecta_proyectos", %{
                 request_id: req(),
                 question: "¿Cuál es el criterio del ayuntamiento de Sotogrande para licencias?"
               })

      refute Map.has_key?(reported, :area)
      assert gap(w, gap_id).area == nil

      # Asignar el gap a normativa (owner role:direccion).
      assert {:ok, %{results: [%{ok: true}]}} =
               UpdateGap.run(w.d, "socio_tecnico", %{
                 action: :assign,
                 ids: [gap_id],
                 area: "normativa"
               })

      assert gap(w, gap_id).area == "normativa"

      # El socio técnico lo cierra.
      assert {:ok, %{results: [%{ok: true, effects: effects}]}} =
               Decide.run(w.d, "socio_tecnico", %{
                 request_id: req(),
                 ids: [gap_id],
                 action: :close_gap,
                 close_reason: :not_applicable
               })

      assert Enum.any?(effects, &String.contains?(&1, "closed"))
      assert gap(w, gap_id).state == :closed
    end
  end
end
