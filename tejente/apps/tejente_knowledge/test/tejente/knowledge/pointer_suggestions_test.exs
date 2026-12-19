defmodule Tejente.Knowledge.PointerSuggestionsTest.FailingEmbedder do
  @moduledoc "The embeddings are down."
  def model(_scope), do: "hashing-64"
  def embed(_scope, _texts, _input), do: {:error, "down"}
end

defmodule Tejente.Knowledge.PointerSuggestionsTest.FailingIndex do
  @moduledoc "The index answers everything but the search of pointers, which breaks."
  alias Tejente.Knowledge.Test.InMemory.VectorIndex

  def nearest(_scope, _vector, _k, %{kinds: [:pointer]}), do: raise("the index is down")
  def nearest(scope, vector, k, filter), do: VectorIndex.nearest(scope, vector, k, filter)

  for {name, args} <- [
        upsert: 4,
        remove: 2,
        remove_aliases: 2,
        set_area: 4,
        indexed: 2,
        models: 1
      ] do
    vars = Macro.generate_arguments(args, __MODULE__)

    def unquote(name)(unquote_splicing(vars)),
      do: VectorIndex.unquote(name)(unquote_splicing(vars))
  end
end

defmodule Tejente.Knowledge.PointerSuggestionsTest do
  @moduledoc """
  PT36–PT40 (SPRINT-027, ADR-064): the vector of a pointer and the pointers suggested to a claim being proposed,
  in a network of simulation, with a double of embeddings that knows one synonym.
  """
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.SimulationFixture, except: [setup: 0, setup: 1, link: 4, link: 5]

  alias Tejente.Knowledge.Claims.Application.{Decide, Propose}
  alias Tejente.Knowledge.Entities.Application.{Create, DeclareType}
  alias Tejente.Knowledge.Pointers.Application.{Health, Retire, Update}
  alias Tejente.Knowledge.Pointers.Application.Propose, as: ProposePointer
  alias Tejente.Knowledge.PointerSuggestionsTest.{FailingEmbedder, FailingIndex}
  alias Tejente.Knowledge.Test.InMemory.SynonymEmbedder
  alias Tejente.Knowledge.Test.SimulationFixture, as: Sim

  @direction "socia_directora"
  @architect "arquitecta_proyectos"
  @claim "El stock de material en el almacén se revisa cada lunes."
  @description "existencias de material en el almacén"

  setup do
    w = Sim.setup()
    w = %{w | d: %{w.d | embedder: SynonymEmbedder}}

    for area <- ["proyectos", "finanzas"] do
      {:ok, _} =
        DeclareType.run(w.d, @direction, %{
          request_id: req(),
          area: area,
          name: "sistema",
          kind: :system
        })
    end

    %{w: w, erp: entity!(w, "proyectos", "ERP"), payroll: entity!(w, "finanzas", "Nóminas")}
  end

  defp entity!(w, area, name) do
    {:ok, %{entity_id: id}} =
      Create.run(w.d, @direction, %{request_id: req(), area: area, type: "sistema", name: name})

    id
  end

  defp proposed!(w, destination, fields \\ %{}) do
    cmd =
      Map.merge(
        %{
          request_id: req(),
          area: "proyectos",
          name: "Existencias de material",
          description: @description,
          destination: destination,
          mcp: %{name: "erp-mcp"},
          tool: "get_stock"
        },
        Map.new(fields)
      )

    {:ok, %{pointer_id: id}} = ProposePointer.run(w.d, @direction, cmd)
    id
  end

  defp pointer!(w, destination, fields \\ %{}) do
    id = proposed!(w, destination, fields)
    {:ok, _} = Decide.run(w.d, @direction, %{request_id: req(), ids: [id], action: :approve})
    id
  end

  defp propose!(w, actor, fields \\ %{}) do
    {:ok, result} =
      Propose.run(w.d, actor, cmd(Map.merge(%{area: "proyectos", text: @claim}, Map.new(fields))))

    result
  end

  defp suggested(result), do: Enum.map(Map.get(result, :suggested_pointers, []), & &1.id)
  defp vector?(w, id), do: w.d.vectors.indexed(w.d.scope, [id]) == [id]
  defp links(w), do: db(w).pointer_links

  test "PT36 approving indexes the pointer; editing it indexes the new text; retiring takes it out",
       %{w: w, erp: erp} do
    id = proposed!(w, erp)
    refute vector?(w, id)

    {:ok, _} = Decide.run(w.d, @direction, %{request_id: req(), ids: [id], action: :approve})
    assert vector?(w, id)
    assert %{meta: %{kind: :pointer, area: "proyectos"}, vector: before} = vector(w, id)

    {:ok, _} =
      Update.run(w.d, @direction, %{request_id: req(), id: id, description: "horario del comedor"})

    assert vector(w, id).vector != before

    {:ok, _} = Retire.run(w.d, @direction, %{request_id: req(), id: id, reason: "ya no"})
    refute vector?(w, id)
  end

  test "PT36 a failing embedder breaks neither the approval nor the edit, and the health process indexes it later",
       %{w: w, erp: erp} do
    broken = %{w | d: %{w.d | embedder: FailingEmbedder}}
    id = proposed!(w, erp)

    assert {:ok, %{results: [%{ok: true}]}} =
             Decide.run(broken.d, @direction, %{request_id: req(), ids: [id], action: :approve})

    refute vector?(w, id)
    assert {:ok, _} = Health.run(broken.d)
    refute vector?(w, id)
    assert {:ok, _} = Health.run(w.d)
    assert vector?(w, id)
  end

  test "PT37 a claim with a synonym suggests the pointer and links nothing", %{w: w, erp: erp} do
    id = pointer!(w, erp)
    result = propose!(w, @architect)

    assert %{status: :queued, suggested_pointers: [suggestion]} = result

    assert %{
             id: ^id,
             name: "Existencias de material",
             description: @description,
             kind: :system,
             similarity: similarity
           } = suggestion

    assert similarity >= 0.75
    assert links(w) == []
  end

  test "PT37 a dry run suggests and creates nothing", %{w: w, erp: erp} do
    id = pointer!(w, erp)
    before = db(w)
    assert %{status: :dry_run_ok} = result = propose!(w, @architect, dry_run: true)
    assert suggested(result) == [id]
    assert db(w) == before
  end

  test "PT37 repeating a request answers the same claim without storing suggestions", %{
    w: w,
    erp: erp
  } do
    pointer!(w, erp)
    first = propose!(w, @architect, request_id: "once")
    again = propose!(w, @architect, request_id: "once")
    assert again.claim_id == first.claim_id
    assert suggested(again) == []
    refute inspect(db(w).idempotency["propose:once"]) =~ "Existencias"
  end

  test "PT38 at most three, none below the threshold", %{w: w, erp: erp} do
    ids = for n <- 1..4, do: pointer!(w, erp, name: "Existencias de material #{n}")
    other = pointer!(w, erp, name: "Comedor", description: "horario de comidas")

    found = suggested(propose!(w, @architect))
    assert length(found) == 3
    assert Enum.all?(found, &(&1 in ids))
    refute other in found
  end

  test "PT38 the threshold of the network decides", %{w: w, erp: erp} do
    pointer!(w, erp)
    strict = %{w | d: %{w.d | config: %{w.d.config | pointer_suggestion_threshold: 0.999}}}
    assert suggested(propose!(strict, @architect, dry_run: true)) == []
  end

  test "PT39 nothing proposed, retired, of an area or of a destination the actor does not see", %{
    w: w,
    erp: erp,
    payroll: payroll
  } do
    proposed!(w, erp)
    gone = pointer!(w, erp)
    {:ok, _} = Retire.run(w.d, @direction, %{request_id: req(), id: gone, reason: "ya no"})
    hidden_destination = pointer!(w, payroll)
    hidden_area = pointer!(w, erp, area: "finanzas")

    assert suggested(propose!(w, @architect, dry_run: true)) == []

    assert Enum.sort(suggested(propose!(w, @direction, dry_run: true))) ==
             Enum.sort([hidden_destination, hidden_area])
  end

  test "PT40 a failure of the search of pointers leaves the proposal as it was", %{
    w: w,
    erp: erp
  } do
    pointer!(w, erp)
    broken = %{w | d: %{w.d | vectors: FailingIndex}}

    assert %{status: :queued, claim_id: claim} = result = propose!(broken, @architect)
    assert suggested(result) == []
    assert claim(w, claim)
  end

  test "PT37 an import suggests nothing", %{w: w, erp: erp} do
    pointer!(w, erp)

    {:ok, result} =
      Propose.run(w.d, @architect, cmd(%{area: "proyectos", text: @claim}), %{
        import: %{job: "import_1"}
      })

    assert suggested(result) == []
  end

  defp vector(w, id), do: Tejente.Knowledge.Test.InMemory.OMap.get(db(w).vectors, id)
end
