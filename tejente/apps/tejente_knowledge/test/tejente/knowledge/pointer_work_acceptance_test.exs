defmodule Tejente.Knowledge.PointerWorkAcceptanceTest do
  @moduledoc """
  PT-ACCEPT of the whole work (SPRINT-027, `work_727af366…`): in a network of simulation that the test creates, on
  real Postgres, from declaring the type and the ERP to migrating the old pointer claims and closing a gap with a
  pointer. The embeddings are a double that knows one synonym; nothing leaves the machine.
  """
  use ExUnit.Case, async: false

  import Tejente.Knowledge.Test.SimulationFixture, except: [setup: 0, setup: 1, link: 4, link: 5]

  alias Tejente.Knowledge.Claims.Application.{Decide, MigrateLegacyPointers, Propose}
  alias Tejente.Knowledge.Entities.Application.{Create, DeclareType, Delete}
  alias Tejente.Knowledge.Gaps.Application.ReportGap
  alias Tejente.Knowledge.Pointers.Application.{Get, Health, Link, Revise, Update, Verify}
  alias Tejente.Knowledge.Pointers.Application.Propose, as: ProposePointer
  alias Tejente.Knowledge.Pointers.Application.Search, as: SearchPointers
  alias Tejente.Knowledge.Search.Application.GetClaim
  alias Tejente.Knowledge.Shared.Domain.Area
  alias Tejente.Knowledge.Shared.Infrastructure.Repo
  alias Tejente.Knowledge.Skills.Application.Publish
  alias Tejente.Knowledge.Test.InMemory.{Clock, SynonymEmbedder}
  alias Tejente.Knowledge.Test.{LegacyPointer, Postgres}
  alias Tejente.Knowledge.Test.SimulationFixture, as: Sim

  @moduletag :postgres

  @direction "socia_directora"
  @architect "arquitecta_proyectos"
  @site "arquitecto_obra"
  @contact "laboratorio.externo@correo.example"

  setup_all do: Postgres.real_connections()

  setup do
    product = %Area{id: "producto", owner: "role:direccion", policy: policy(level: :open)}
    w = Sim.setup(areas: Sim.areas() ++ [product])
    d = struct!(w.d, Postgres.empty_stores())
    %{w: %{w | d: %{d | embedder: SynonymEmbedder}}}
  end

  defp type!(w, area, name, kind),
    do:
      {:ok, _} =
        DeclareType.run(w.d, @direction, %{request_id: req(), area: area, name: name, kind: kind})

  defp entity!(w, fields) do
    {:ok, %{entity_id: id}} =
      Create.run(w.d, @direction, Map.merge(%{request_id: req()}, Map.new(fields)))

    id
  end

  defp decide!(w, id) do
    {:ok, %{results: [%{ok: true}]}} =
      Decide.run(w.d, @direction, %{request_id: req(), ids: [id], action: :approve})
  end

  defp pointer!(w, fields) do
    {:ok, %{pointer_id: id}} =
      ProposePointer.run(w.d, @architect, Map.merge(%{request_id: req()}, Map.new(fields)))

    decide!(w, id)
    id
  end

  defp link!(w, pointer, claim, note),
    do:
      {:ok, _} =
        Link.run(w.d, @direction, %{
          request_id: req(),
          id: pointer,
          target: claim,
          use_note: note
        })

  defp answer(w, actor, claim) do
    {:ok, result} = GetClaim.run(w.d, actor, %{id: claim})
    Map.get(result, :pointers, [])
  end

  defp count(table),
    do: Repo.query!("SELECT count(*) FROM knowledge.#{table}").rows |> hd() |> hd()

  test "PT-ACCEPT the whole work, end to end", %{w: w} do
    # 1. the type, the ERP and a skill of the library
    type!(w, "proyectos", "sistema", :system)
    type!(w, "proyectos", "persona", :person)
    type!(w, "finanzas", "sistema", :system)
    erp = entity!(w, area: "proyectos", type: "sistema", name: "ERP")

    {:ok, _} =
      Publish.run(w.d, @architect, %{
        request_id: req(),
        area: "detalles",
        name: "leer-erp",
        version: "1.0.0",
        file: %{content: "PK-zip", name: "s.zip", media_type: "application/zip"},
        confirm: true
      })

    # 2. proposed and approved: a system, with its MCP and its skill
    pointer =
      pointer!(w,
        area: "proyectos",
        name: "Existencias de material",
        description: "existencias de material en el almacén",
        destination: erp,
        mcp: %{name: "erp-mcp", source: "catálogo interno"},
        tool: "get_stock",
        skill: %{area: "detalles", name: "leer-erp"}
      )

    # 3. two claims with their own note
    first = active_claim(w, area: "proyectos", text: "La fachada usa lana mineral de 8 cm.")
    second = active_claim(w, area: "proyectos", text: "Los pedidos salen los viernes.")
    link!(w, pointer, first, "Comprobar que hay lana.")
    link!(w, pointer, second, "Mirar qué falta antes de pedir.")

    assert [%{id: ^pointer, use_note: "Comprobar que hay lana."} = seen] =
             answer(w, @architect, first)

    assert [%{id: ^pointer, use_note: "Mirar qué falta antes de pedir."}] =
             answer(w, @architect, second)

    assert seen.instruction =~ "get_stock"
    assert seen.instructions.mcp.name == "erp-mcp"
    assert seen.instructions.skill.name == "leer-erp"

    # 4. the description changes in one place and both claims see it
    {:ok, _} =
      Update.run(w.d, @architect, %{
        request_id: req(),
        id: pointer,
        description: "existencias de material en el almacén y la obra"
      })

    for claim <- [first, second] do
      assert [%{description: "existencias de material en el almacén y la obra"}] =
               answer(w, @architect, claim)
    end

    # 5. new instructions: the previous ones rule until the owner approves
    {:ok, %{revision_id: revision}} =
      Revise.run(w.d, @architect, %{request_id: req(), id: pointer, tool: "get_stock_v2"})

    assert [%{instructions: %{tool: "get_stock"}}] = answer(w, @architect, first)
    decide!(w, revision)
    assert [%{instructions: %{tool: "get_stock_v2"}}] = answer(w, @architect, first)

    # 6. a member of the network is reached by handoff
    member =
      entity!(w,
        area: "proyectos",
        type: "persona",
        name: "Jefe de obra",
        person_kind: :member,
        member_id: @site
      )

    by_handoff =
      pointer!(w,
        area: "proyectos",
        name: "Estado de la obra",
        description: "Cómo va la obra",
        destination: member
      )

    third = active_claim(w, area: "proyectos", text: "La obra se visita los martes.")
    link!(w, by_handoff, third, "Preguntar el avance.")
    assert [%{instruction: instruction}] = answer(w, @architect, third)
    assert instruction =~ "handoff"

    # 7. whoever does not see the destination does not see the pointer
    payroll = entity!(w, area: "finanzas", type: "sistema", name: "Nóminas")

    {:ok, %{pointer_id: hidden}} =
      ProposePointer.run(w.d, @direction, %{
        request_id: req(),
        area: "proyectos",
        name: "Existencias de material reservadas",
        description: "existencias de material en el almacén",
        destination: payroll,
        mcp: %{name: "nominas-mcp"},
        tool: "get"
      })

    decide!(w, hidden)
    assert {:error, %{code: :not_found}} = Get.run(w.d, @architect, %{id: hidden})
    assert {:ok, _} = Get.run(w.d, @direction, %{id: hidden})

    # 8. broken: the panel, the notice and, unanswered, the gap
    {:ok, _} =
      Verify.run(w.d, @architect, %{
        request_id: req(),
        id: pointer,
        outcome: :broken,
        reason: "El ERP no responde"
      })

    assert {:ok, %{pointers: [%{id: ^pointer}]}} =
             SearchPointers.run(w.d, @architect, %{health: :broken})

    assert count("handoffs") == 1
    Clock.advance_days(w.env, 4)
    assert {:ok, %{gaps: [_]}} = Health.run(w.d)

    # 9. a new claim with a synonym suggests it, and links nothing
    links = count("pointer_links")

    assert {:ok, %{suggested_pointers: suggested}} =
             Propose.run(
               w.d,
               @architect,
               cmd(%{area: "proyectos", text: "El stock de material en el almacén y la obra."})
             )

    assert [%{id: ^pointer, kind: :system}] = suggested
    assert count("pointer_links") == links

    # 10. deleting an external person retires the pointer and purges the contact
    lab =
      entity!(w,
        area: "proyectos",
        type: "persona",
        name: "Laboratorio Externo",
        person_kind: :external
      )

    to_lab =
      pointer!(w,
        area: "proyectos",
        name: "Ensayos",
        description: "Resultados de los ensayos",
        destination: lab,
        contact: @contact,
        procedure: "Escribir al laboratorio"
      )

    {:ok, _} =
      Delete.run(w.d, @direction, %{request_id: req(), id: lab, reason: "supresión"}, %{
        admin: true
      })

    assert {:error, %{code: :not_found}} = Get.run(w.d, @direction, %{id: to_lab})
    assert w.d.vectors.indexed(w.d.scope, [to_lab]) == []

    for table <- Map.keys(Tejente.Knowledge.Entities.Infrastructure.EctoEntityPurge.inventory()),
        [row] <- Repo.query!("SELECT t::text FROM knowledge.#{table} t").rows,
        do: refute(row =~ @contact, table)

    # 11. the two old pointer claims become a pointer and a fact each
    old =
      for {text, tool} <- [
            {"Los roles se leen en el propio sistema.", "manage_areas action list"},
            {"Las suscripciones se leen en el propio sistema.", "list_subscriptions"}
          ] do
        {:ok, %{claim_id: id}} =
          LegacyPointer.propose(w.d, @direction, %{
            request_id: req(),
            type: :pointer,
            area: "producto",
            text: text,
            pointer: %{system: "Tejente MCP", locator: tool},
            source: %{location: "drive://producto.md", excerpt: text}
          })

        id
      end

    {:ok, %{claims: proposed}} = MigrateLegacyPointers.run(w.d, %{})
    for %{claim_id: id, pointer_id: new} <- proposed, id in old, do: decide!(w, new)
    {:ok, %{claims: migrated}} = MigrateLegacyPointers.run(w.d, %{})
    migrated = Enum.filter(migrated, &(&1.claim_id in old))
    assert Enum.map(migrated, & &1.status) == [:migrated, :migrated]
    for %{fact_id: fact} <- migrated, do: decide!(w, fact)

    for %{fact_id: fact} <- migrated do
      assert [%{instructions: %{mcp: %{name: "Tejente MCP"}}}] = answer(w, @direction, fact)
    end

    # 12. a question for live data is closed with a pointer
    {:ok, %{gap_id: gap}} =
      ReportGap.run(w.d, @site, %{
        request_id: req(),
        question: "¿Cuánto yeso queda hoy?",
        suggested_area: "proyectos"
      })

    {:ok, %{results: [%{ok: true}]}} =
      Decide.run(w.d, @direction, %{
        request_id: req(),
        ids: [gap],
        action: :close_gap,
        close_reason: :live_data,
        pointer:
          pointer!(w,
            area: "proyectos",
            name: "Yeso",
            description: "Yeso",
            destination: erp,
            mcp: %{name: "erp-mcp"},
            tool: "get_stock"
          )
      })

    assert %{state: :closed, close_reason: :live_data} = w.d.gaps.get(w.d.scope, gap)
  end
end
