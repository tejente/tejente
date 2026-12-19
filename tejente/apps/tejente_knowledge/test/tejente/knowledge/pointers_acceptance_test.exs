defmodule Tejente.Knowledge.PointersAcceptanceTest do
  @moduledoc """
  PT-ACCEPT (SPRINT-024): acceptance of the first cut of «pointers» in a network of simulation that the test
  creates, on real Postgres (no sandbox: locks and transactions as in production). In order: the owner declares the
  type «sistema» and the ERP entity exists; a writer proposes a pointer to it with the MCP and the tool; nobody else
  sees it, not even in the search, and the owner finds it in the review queue and approves it with `decide`; the
  instructions are then revised: while the owner has not decided, everybody reads the ones that rule and only the
  author and the owner read the new ones; approving makes them rule. A pointer to an entity the reader does not see
  is not there for them, and a secret is refused. The people are plain actors of the world: no MCP, no HTTP; those
  edges have their own tests.
  """
  use ExUnit.Case, async: false

  import Tejente.Knowledge.Test.SimulationFixture, except: [setup: 0, setup: 1]

  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Entities.Application.{Create, DeclareType}
  alias Tejente.Knowledge.Pointers.Application.{Get, Propose, Revise, Search}
  alias Tejente.Knowledge.Search.Application.Explore
  alias Tejente.Knowledge.Shared.Domain.Area
  alias Tejente.Knowledge.Shared.Infrastructure.Repo
  alias Tejente.Knowledge.Test.Postgres
  alias Tejente.Knowledge.Test.SimulationFixture, as: Sim

  @moduletag :postgres

  @direction "socia_directora"
  @architect "arquitecta_proyectos"
  @site "arquitecto_obra"

  setup_all do: Postgres.real_connections()

  setup do
    guarded = %Area{
      id: "contratos",
      owner: "role:direccion",
      policy: policy(level: :open, forbidden_data: ["(?i)(password|token)\\s*[:=]\\s*\\S+"])
    }

    w = Sim.setup(areas: Sim.areas() ++ [guarded])
    w = %{w | d: struct!(w.d, Postgres.empty_stores())}

    {:ok, _} =
      DeclareType.run(w.d, @direction, %{
        request_id: req(),
        area: "proyectos",
        name: "sistema",
        kind: :system
      })

    {:ok, _} =
      DeclareType.run(w.d, @direction, %{
        request_id: req(),
        area: "finanzas",
        name: "sistema",
        kind: :system
      })

    erp = entity!(w, @architect, %{area: "proyectos", name: "ERP de proyectos"})
    payroll = entity!(w, @direction, %{area: "finanzas", name: "Nóminas"})
    %{w: w, erp: erp, payroll: payroll}
  end

  defp entity!(w, actor, fields) do
    {:ok, %{entity_id: id}} =
      Create.run(w.d, actor, Map.merge(%{request_id: req(), type: "sistema"}, fields))

    id
  end

  defp decide(w, actor, ids, action, extra \\ %{}) do
    {:ok, %{results: results}} =
      Decide.run(w.d, actor, Map.merge(%{request_id: req(), ids: ids, action: action}, extra))

    results
  end

  defp count(table, state),
    do:
      Repo.query!("SELECT count(*) FROM knowledge.#{table} WHERE state = $1", [state]).rows
      |> hd()
      |> hd()

  test "PT-ACCEPT the writer proposes, the owner approves, the instructions are revised and decided, and what is not seen does not exist",
       %{w: w, erp: erp, payroll: payroll} do
    # 1. the architect proposes a pointer to the ERP: it is proposed and only she and the owners know it
    assert {:ok, %{pointer_id: id, revision_id: first, state: :proposed}} =
             Propose.run(w.d, @architect, %{
               request_id: req(),
               area: "proyectos",
               name: "ERP: proyectos y presupuestos",
               description: "Datos económicos de cada proyecto: presupuesto, facturas y plazos",
               destination: erp,
               mcp: %{name: "erp-mcp", source: "catálogo interno"},
               tool: "get_project",
               params: %{"project" => "{externalId}"},
               access_note: "Cuenta compartida de administración; la pide quien tenga acceso"
             })

    assert {:error, %{code: :not_found}} = Get.run(w.d, @site, %{id: id})
    assert {:ok, %{total: 0}} = Search.run(w.d, @site)

    assert {:ok, %{state: :proposed, pending: %{id: ^first}}} =
             Get.run(w.d, @architect, %{id: id})

    assert [%{ok: false, error: %{code: :forbidden}}] = decide(w, @architect, [id], :approve)

    # 2. the owner finds it in the review queue and approves it with decide
    assert {:ok,
            %{
              review: %{
                pointers: [%{id: ^id, instructions: %{tool: "get_project"}}],
                totals: totals
              }
            }} =
             Explore.run(w.d, @direction, %{mode: :to_review})

    assert totals.pointers == 1 and totals.pointer_revisions == 0
    assert [%{ok: true}] = decide(w, @direction, [id], :approve)

    assert {:ok, %{pointers: [%{id: ^id, state: :active}], total: 1}} = Search.run(w.d, @site)

    assert {:ok, %{state: :active, current: %{tool: "get_project", id: ^first}}} =
             Get.run(w.d, @site, %{id: id})

    # 3. the architect revises the instructions: pending, hidden to the site architect, who reads the ones that rule
    assert {:ok, %{revision_id: second, state: :pending, changed: [:tool]}} =
             Revise.run(w.d, @architect, %{request_id: req(), id: id, tool: "get_project_budget"})

    assert {:ok, %{current: %{tool: "get_project"}} = seen} = Get.run(w.d, @site, %{id: id})
    refute Map.has_key?(seen, :pending)

    for who <- [@architect, @direction] do
      assert {:ok,
              %{
                current: %{tool: "get_project"},
                pending: %{id: ^second, tool: "get_project_budget"}
              }} =
               Get.run(w.d, who, %{id: id})
    end

    assert {:error, %{code: :revision_pending, message: message}} =
             Revise.run(w.d, @architect, %{request_id: req(), id: id, procedure: "Otra"})

    assert message =~ second

    assert {:ok, %{review: %{pointer_revisions: [%{id: ^second, changed: [:tool]}]}}} =
             Explore.run(w.d, @direction, %{mode: :to_review})

    assert [%{ok: false, error: %{code: :not_found}}] = decide(w, @site, [second], :approve)
    assert [%{ok: true}] = decide(w, @direction, [second], :approve)

    assert {:ok,
            %{current: %{tool: "get_project_budget", mcp: %{name: "erp-mcp"}}} = after_approval} =
             Get.run(w.d, @site, %{id: id})

    refute Map.has_key?(after_approval, :pending)

    # 4. a pointer to an entity the reader does not see does not exist for them
    assert {:ok, %{pointer_id: hidden}} =
             Propose.run(w.d, @direction, %{
               request_id: req(),
               area: "proyectos",
               name: "Nóminas",
               description: "Cuadro de nóminas",
               destination: payroll,
               mcp: %{name: "payroll-mcp"},
               tool: "get_payroll"
             })

    assert [%{ok: true}] = decide(w, @direction, [hidden], :approve)
    assert {:ok, %{state: :active}} = Get.run(w.d, @direction, %{id: hidden})
    assert {:error, %{code: :not_found}} = Get.run(w.d, @architect, %{id: hidden})
    assert {:ok, %{total: 1}} = Search.run(w.d, @architect)
    assert {:ok, %{total: 2}} = Search.run(w.d, @direction)

    # 5. a secret is refused saying the kind of data, and nothing is kept
    assert {:error, %{code: :forbidden_data, message: m}} =
             Propose.run(w.d, @architect, %{
               request_id: req(),
               area: "contratos",
               name: "Otro",
               description: "d",
               destination: erp,
               mcp: %{name: "erp-mcp"},
               tool: "t",
               procedure: "Entrar con password: hunter2"
             })

    assert m =~ "Forbidden data"

    # what is in the database: two pointers active, three revisions approved, no one pending
    assert count("pointers", "active") == 2
    assert count("pointer_revisions", "approved") == 3
    assert count("pointer_revisions", "pending") == 0
    assert count("pointers", "proposed") == 0
  end
end
