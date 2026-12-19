defmodule Tejente.Knowledge.Simulation.LifecycleTest do
  @moduledoc """
  Escenarios 3, 4 y 6 del plan de simulación: el ciclo de vida del conocimiento
  que caduca o se contradice — cambio de normativa con aviso a suscritos, disputa
  con cascada de sospecha, y caducidad de un material con sus dependientes.
  """
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.SimulationFixture

  alias Tejente.Knowledge.Claims.Application.{Decide, ExpireClaims}
  alias Tejente.Knowledge.Disputes.Application.Dispute
  alias Tejente.Knowledge.History.Application.Trace
  alias Tejente.Knowledge.Subscriptions.Application.Subscribe
  alias Tejente.Knowledge.Test.InMemory.Clock

  describe "escenario 3 — cambio de normativa" do
    test "el cambio avisa a los suscritos y deja sospechoso al proyecto que dependía de la norma vieja" do
      w = setup()

      norm =
        active_claim(w, area: "normativa", text: "El ayuntamiento exige 2 plazas por vivienda.")

      proyecto =
        active_claim(w, area: "proyectos", text: "El proyecto A reserva 2 plazas por vivienda.")

      link(w, "socio_tecnico", proyecto, norm)

      {:ok, _} =
        Subscribe.run(w.d, "arquitecta_proyectos", %{
          request_id: req(),
          target: %{area: "normativa"},
          events: [:change]
        })

      # El socio técnico cambia la norma (misma claim, nueva versión).
      assert norm ==
               active_claim(w,
                 area: "normativa",
                 type: :change,
                 about: norm,
                 text: "El ayuntamiento exige 3 plazas por vivienda."
               )

      updated = claim(w, norm)
      assert updated.state == :active
      assert updated.version == 2
      assert updated.text =~ "3 plazas"

      # El proyecto que dependía de la norma vieja queda sospechoso.
      assert claim(w, proyecto).state == :suspect

      # La suscrita recibe el aviso de cambio.
      summaries =
        w
        |> delivered("arquitecta_proyectos")
        |> Enum.flat_map(& &1.notice.items)
        |> Enum.map(& &1.summary)

      assert Enum.any?(summaries, &String.contains?(&1, "Changed"))
    end
  end

  describe "escenario 4 — detalle que falló" do
    test "la disputa marca el detalle y deja sospechoso al proyecto que depende de él, con trace" do
      w = setup()

      detalle =
        active_claim(w, area: "detalles", text: "Cubierta invertida: lámina impermeable tipo X.")

      proyecto =
        active_claim(w,
          area: "proyectos",
          text: "El edificio B usa la cubierta invertida tipo X."
        )

      link(w, "socio_tecnico", proyecto, detalle)

      {:ok, dsp} =
        Dispute.run(w.d, "arquitecto_obra", %{
          request_id: req(),
          id: detalle,
          type: :doubtful,
          reason: "La lámina X filtra en la obra del edificio B."
        })

      assert dsp.state == :disputed
      assert claim(w, detalle).state == :disputed
      assert claim(w, proyecto).state == :suspect

      # El trace desde el detalle muestra al proyecto que depende de él.
      assert {:ok, %{nodes: nodes}} =
               Trace.run(w.d, "arquitecto_obra", %{id: detalle, direction: :down})

      assert Enum.any?(nodes, &(&1.id == proyecto))

      # La dueña de detalles resuelve: aprueba (el detalle se mantiene) y la sospecha se limpia.
      {:ok, res} =
        Decide.run(w.d, "arquitecta_proyectos", %{
          request_id: req(),
          ids: [dsp.dispute_id],
          action: :approve
        })

      assert [%{ok: true}] = res.results
      assert claim(w, detalle).state == :active
      assert claim(w, proyecto).state == :active
    end
  end

  describe "escenario 6 — material discontinuado" do
    test "al caducar un material, los proyectos que dependen de él quedan sospechosos" do
      w = setup()

      teja =
        active_claim(w,
          area: "detalles",
          text: "Cubierta con teja cerámica modelo T-200.",
          valid_until: ~U[2026-12-20 10:00:00Z]
        )

      proyecto =
        active_claim(w, area: "proyectos", text: "El edificio C especifica teja T-200.")

      link(w, "socio_tecnico", proyecto, teja)

      # El proveedor deja de fabricar: pasa la fecha y corre el proceso de caducidad.
      Clock.advance_days(w.env, 15)
      {:ok, %{expired: expired}} = ExpireClaims.run(w.d)

      assert teja in expired
      assert claim(w, teja).state == :expired
      assert claim(w, proyecto).state == :suspect
    end
  end
end
