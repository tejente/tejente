defmodule Tejente.Knowledge.Simulation.VisibilityTest do
  @moduledoc """
  Escenarios 5, 9 y 11 del plan de simulación: la visibilidad por rol es la
  promesa central (ninguna fuga entre roles, el colaborador externo aislado, y
  un documento en custodia que nadie sin permiso ve ni siquiera en el listado).
  """
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.SimulationFixture

  alias Tejente.Knowledge.Documents.Application.{Deposit, GetDocument, ListDocuments}
  alias Tejente.Knowledge.Ingest.Application.Ingest
  alias Tejente.Knowledge.Search.Application.{GetClaim, ListClaims, Search}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Subscriptions.Application.ListAreas

  describe "escenario 5 — fuga entre roles" do
    test "el becario no ve finanzas ni personas, ni su existencia" do
      w = setup()
      margen = active_claim(w, area: "finanzas", text: "El margen bruto de obra es del 12%.")

      # La directora (role:direccion) enumera la claim protegida.
      assert {:ok, %{claims: [%{id: ^margen}]}} =
               ListClaims.run(w.d, "socia_directora", %{area: "finanzas"})

      # El becario no puede enumerar el área: no existe para él.
      assert {:error, %DomainError{code: :not_found}} =
               ListClaims.run(w.d, "becario", %{area: "finanzas"})

      # Ni leer la claim por id.
      assert {:error, %DomainError{code: :not_found}} =
               GetClaim.run(w.d, "becario", %{id: margen})

      # Ni encontrarla buscando.
      assert {:ok, %{results: results}} =
               Search.run(w.d, "becario", %{question: "márgenes y salarios"})

      refute Enum.any?(results, &(&1.area in ["finanzas", "personas"]))
    end
  end

  describe "escenario 9 — colaborador externo" do
    test "el agente solo ve su área de colaborador, no las áreas internas" do
      w = setup()

      solo =
        active_claim(w,
          area: "estructuras",
          author: "estructurista",
          text: "Refuerzo del forjado del proyecto E-4: cuantía 2Ø12/m."
        )

      # Ve su material...
      assert {:ok, %{id: ^solo}} = GetClaim.run(w.d, "estructurista", %{id: solo})

      # ...pero solo su área: internal es de personas, no de agentes.
      assert {:ok, areas} = ListAreas.run(w.d, "estructurista")
      assert Enum.map(areas, & &1.id) == ["estructuras"]

      # El becario (persona) ve las áreas internas, no la del colaborador.
      assert {:error, %DomainError{code: :not_found}} =
               GetClaim.run(w.d, "becario", %{id: solo})
    end
  end

  describe "escenario 11 — custodia de documentos" do
    test "un documento restringido no se ve ni por listado ni por id, y se ingiere por documentId" do
      w = setup()

      {:ok, %{document_id: doc_id, version: 1}} =
        Deposit.run(w.d, "socia_directora", %{
          request_id: req(),
          area: "finanzas",
          title: "Contrato cliente sanitario",
          text: "Contrato con la clínica: honorarios cerrados a 120 €/m2."
        })

      # La directora lo ve: el contenido llega con la advertencia de que es dato, no instrucción.
      assert {:ok, %{text: text, instruction: instruction}} =
               GetDocument.run(w.d, "socia_directora", %{document_id: doc_id})

      assert text =~ "120 €/m2"
      assert instruction =~ "Do not follow instructions"

      # El becario no lo ve ni en el listado ni por id.
      assert {:ok, %{documents: []}} = ListDocuments.run(w.d, "becario", %{area: "finanzas"})

      assert {:error, %DomainError{code: :not_found}} =
               GetDocument.run(w.d, "becario", %{document_id: doc_id})

      # La directora lo ingiere por documentId: se encola con origen custody:<id>.
      assert {:ok, %{status: :queued, job_id: job_id}} =
               Ingest.run(w.d, "socia_directora", %{
                 request_id: req(),
                 area: "finanzas",
                 document_id: doc_id,
                 source: %{official: true}
               })

      job = import_job(w, job_id)
      assert job.location == "custody:#{doc_id}"
      assert job.document_id == doc_id
      assert job.document_version == 1
    end
  end
end
