defmodule Tejente.Knowledge.PointerPurgeTest.DownHandoffs do
  @moduledoc "A handoff store that cannot save."
  def save(_tx, _handoff), do: raise("the handoffs are down")
end

defmodule Tejente.Knowledge.PointerPurgeTest do
  @moduledoc """
  PT41–PT43 (SPRINT-027, ADR-064): deleting the entity a pointer points at retires it in the same operation and
  leaves no personal data of it anywhere, on real Postgres; and the embedding of a pointer is metered.
  """
  use ExUnit.Case, async: false

  import Tejente.Knowledge.Test.SimulationFixture, except: [setup: 0, setup: 1, link: 4, link: 5]

  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Entities.Application.{Create, DeclareType, Delete}
  alias Tejente.Knowledge.Entities.Infrastructure.EctoEntityPurge
  alias Tejente.Knowledge.PointerPurgeTest.DownHandoffs
  alias Tejente.Knowledge.Pointers.Application.{Get, Health, Link, Revise, Search, Verify}
  alias Tejente.Knowledge.Pointers.Application.{Notices, Propose}
  alias Tejente.Knowledge.Shared.Infrastructure.{OpenRouter, OpenRouterEmbedder, Repo}
  alias Tejente.Knowledge.Test.InMemory.{Clock, UnitOfWork}
  alias Tejente.Knowledge.Test.Postgres
  alias Tejente.Knowledge.Test.SimulationFixture, as: Sim

  @moduletag :postgres

  @direction "socia_directora"
  @architect "arquitecta_proyectos"
  @contact "gestor.externo@correo.example"
  @other_contact "otro.gestor@correo.example"

  setup_all do: Postgres.real_connections()

  setup do
    w = Sim.setup()
    w = %{w | d: struct!(w.d, Postgres.empty_stores())}

    for area <- ["proyectos", "finanzas"] do
      {:ok, _} =
        DeclareType.run(w.d, @direction, %{
          request_id: req(),
          area: area,
          name: "persona",
          kind: :person
        })
    end

    %{w: w}
  end

  defp person!(w, name, area \\ "proyectos") do
    {:ok, %{entity_id: id}} =
      Create.run(w.d, @direction, %{
        request_id: req(),
        area: area,
        type: "persona",
        name: name,
        person_kind: :external
      })

    id
  end

  defp pointer!(w, destination, fields) do
    cmd =
      Map.merge(
        %{
          request_id: req(),
          area: "proyectos",
          name: "Gestoría de Rosa Quintana",
          description: "Trámites que lleva Rosa Quintana",
          destination: destination,
          contact: @contact,
          procedure: "Escribir a Rosa"
        },
        Map.new(fields)
      )

    {:ok, %{pointer_id: id}} = Propose.run(w.d, @direction, cmd)
    {:ok, _} = Decide.run(w.d, @direction, %{request_id: req(), ids: [id], action: :approve})
    id
  end

  defp delete!(w, entity) do
    {:ok, result} =
      Delete.run(
        w.d,
        @direction,
        %{request_id: req(), id: entity, reason: "derecho de supresión"},
        %{
          admin: true
        }
      )

    result
  end

  # The tables of the inventory with a row that has any of the texts.
  defp mentioning(needles) do
    for {table, _} <- EctoEntityPurge.inventory(),
        rows = Repo.query!("SELECT t::text FROM knowledge.#{table} t").rows,
        Enum.any?(rows, fn [row] -> Enum.any?(needles, &String.contains?(row, &1)) end),
        do: table
  end

  test "PT41 deleting an external person retires their pointers, unlinks, unindexes and purges the contact",
       %{w: w} do
    rosa = person!(w, "Rosa Quintana")
    kept = person!(w, "Gestor Ajeno")
    active = pointer!(w, rosa, %{})
    # one in another area, one still proposed: both carry the contact
    elsewhere = pointer!(w, rosa, area: "finanzas")

    {:ok, %{pointer_id: proposed}} =
      Propose.run(w.d, @architect, %{
        request_id: "rosa-proposed",
        area: "proyectos",
        name: "Rosa Quintana, facturas",
        description: "Facturas",
        destination: rosa,
        contact: @contact,
        procedure: "Pedirlas a Rosa"
      })

    other =
      pointer!(w, kept,
        contact: @other_contact,
        name: "Otro",
        description: "Otra cosa",
        procedure: "Escribir al gestor"
      )

    {:ok, _} =
      Revise.run(w.d, @architect, %{
        request_id: req(),
        id: active,
        access_note: "Rosa Quintana, #{@contact}"
      })

    claim = active_claim(w, area: "proyectos", text: "Los trámites van por la gestoría.")

    {:ok, _} =
      Link.run(w.d, @direction, %{
        request_id: req(),
        id: active,
        target: claim,
        use_note: "Preguntar a Rosa Quintana"
      })

    # broken and unanswered: a handoff and a gap that say the name of the pointer
    {:ok, _} =
      Verify.run(w.d, @architect, %{
        request_id: req(),
        id: active,
        outcome: :broken,
        reason: "#{@contact} no contesta"
      })

    Clock.advance_days(w.env, 4)
    {:ok, %{gaps: [gap]}} = Health.run(w.d)

    ids = [active, elsewhere, proposed]
    assert mentioning([@contact]) != []
    assert mentioning(["Rosa Quintana"]) != []
    assert Enum.sort(w.d.vectors.indexed(w.d.scope, ids)) == Enum.sort([active, elsewhere])

    delete!(w, rosa)

    assert mentioning([@contact, "Rosa Quintana", "Escribir a Rosa"]) == []
    assert w.d.vectors.indexed(w.d.scope, ids) == []
    assert w.d.gaps.get(w.d.scope, gap) == nil

    for id <- ids do
      assert w.d.pointers.links_of(w.d.scope, id) == []

      assert %{state: :retired, name: "", destination: "", reason: "destination deleted"} =
               pointer = w.d.pointers.get(w.d.scope, id)

      # the tombstone says who and when
      assert [%{kind: :retired, by: @direction, at: %DateTime{}}] = pointer.history
      revisions = w.d.pointers.revisions(w.d.scope, id)
      assert revisions != []

      for r <- revisions do
        assert r.contact == nil and r.procedure == nil and r.access_note == nil
        assert r.state in [:approved, :rejected]
      end

      assert {:error, %{code: :not_found}} = Get.run(w.d, @direction, %{id: id})
    end

    # the pointer to somebody else is as it was
    assert {:ok, %{state: :active, current: %{contact: @other_contact}}} =
             Get.run(w.d, @direction, %{id: other})

    assert w.d.vectors.indexed(w.d.scope, [other]) == [other]
    assert {:ok, %{total: 1}} = Search.run(w.d, @direction)
  end

  test "PT41 an owner who does not see the area of a pointer deletes all the same, and is told nothing of it",
       %{w: w} do
    # `detalles` is owned by the architect, who does not see `finanzas`
    {:ok, _} =
      DeclareType.run(w.d, @architect, %{
        request_id: req(),
        area: "detalles",
        name: "persona",
        kind: :person
      })

    {:ok, %{entity_id: rosa}} =
      Create.run(w.d, @architect, %{
        request_id: req(),
        area: "detalles",
        type: "persona",
        name: "Rosa Quintana",
        person_kind: :external
      })

    hidden = pointer!(w, rosa, area: "finanzas")
    assert {:error, %{code: :not_found}} = Get.run(w.d, @architect, %{id: hidden})

    assert {:ok, result} =
             Delete.run(w.d, @architect, %{
               request_id: req(),
               id: rosa,
               reason: "derecho de supresión"
             })

    refute inspect(result, limit: :infinity) =~ hidden
    refute inspect(result, limit: :infinity) =~ "pointer"
    assert mentioning([@contact]) == []
    assert %{state: :retired, destination: ""} = w.d.pointers.get(w.d.scope, hidden)
  end

  test "PT41 a health notice written while the destination is deleted is not saved" do
    # the in-memory world: it has the hook that runs a request between the reads and the lock
    w = Sim.setup()

    {:ok, _} =
      DeclareType.run(w.d, @direction, %{
        request_id: req(),
        area: "proyectos",
        name: "persona",
        kind: :person
      })

    rosa = person!(w, "Rosa Quintana")
    id = pointer!(w, rosa, %{})
    # broken and nobody told yet: the handoffs are down
    down = %{w.d | handoffs: DownHandoffs}

    {:ok, _} =
      Verify.run(down, @architect, %{
        request_id: req(),
        id: id,
        outcome: :broken,
        reason: "#{@contact} no contesta"
      })

    UnitOfWork.before_next_lock(w.env, fn -> delete!(w, rosa) end)

    assert Notices.tell_owner(w.d, id) == :nothing
    assert db(w).handoffs == Tejente.Knowledge.Test.InMemory.OMap.new()
  end

  test "PT42 a pointer cannot be created to an entity that was just deleted", %{w: w} do
    rosa = person!(w, "Rosa Quintana")
    delete!(w, rosa)

    assert {:error, %{code: :not_found}} =
             Propose.run(w.d, @architect, %{
               request_id: req(),
               area: "proyectos",
               name: "Tarde",
               description: "d",
               destination: rosa,
               contact: @contact,
               procedure: "p"
             })

    assert mentioning([@contact]) == []
  end

  describe "the cost" do
    setup do
      previous = Application.get_env(:tejente_knowledge, OpenRouter)
      dimensions = Application.get_env(:tejente_knowledge, :embedding_dimensions)

      on_exit(fn ->
        if previous,
          do: Application.put_env(:tejente_knowledge, OpenRouter, previous),
          else: Application.delete_env(:tejente_knowledge, OpenRouter)
      end)

      # no network: the HTTP is a function, and the model answers vectors of the size of the database
      post = fn _url, _headers, body ->
        inputs = JSON.decode!(body)["input"]
        vector = [1.0 | List.duplicate(0.0, dimensions - 1)]
        data = for i <- 0..(length(inputs) - 1), do: %{index: i, embedding: vector}

        {:ok, 200, JSON.encode!(%{data: data, usage: %{prompt_tokens: 7, cost: 0.001}})}
      end

      Application.put_env(:tejente_knowledge, OpenRouter,
        api_key: "test-key",
        embedding_model: "a/model",
        post: post,
        usage_log: Tejente.Knowledge.Shared.Infrastructure.EctoAiUsageLog
      )

      :ok
    end

    test "PT43 the embedding of a pointer is metered as embed_pointer, with its area", %{w: w} do
      w = %{w | d: %{w.d | embedder: OpenRouterEmbedder}}
      pointer!(w, person!(w, "Gestor"), name: "Gestoría", description: "Trámites")

      assert [["embed_pointer", "embedding", "proyectos"]] =
               Repo.query!(
                 "SELECT operation, kind, area FROM knowledge.ai_usage_log WHERE operation = 'embed_pointer'"
               ).rows
    end
  end
end
