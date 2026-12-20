defmodule TejenteWeb.Mcp.ProcessTest do
  # The server as a whole (MC6): serving, keeping the data, notices in the
  # background, refusing to serve with another embedding model, an unknown actor, a usable database.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog
  import TejenteWeb.Test.McpHelpers

  alias Tejente.Knowledge.Infrastructure.Scheduler
  alias Tejente.Knowledge.Shared.Infrastructure.{Repo, WebhookNotifier}
  alias TejenteWeb.{Boot, Composition}

  @wool "Ventilated facade insulation uses 8 cm mineral wool in zone B."
  @areas [%{"id" => "projects", "owner" => "role:partner", "policy" => %{"level" => "open"}}]

  setup_all do
    real_connections()
    start_server()
  end

  setup %{port: port} do
    network = create_network(unique("p"), @areas)
    marta = member(network, "marta", :person, ["role:partner"])
    {:ok, network: network, marta: marta, port: port}
  end

  defp propose(ctx, id, text) do
    args = %{
      "requestId" => id,
      "type" => "new",
      "area" => "projects",
      "text" => text,
      "source" => %{"location" => "drive://a"}
    }

    call(ctx.port, ctx.marta, ctx.network, "propose", args).body
  end

  test "MC6 migrates, serves the tools and keeps the data", ctx do
    %{message: %{"result" => %{"tools" => tools}}} =
      rpc(ctx.port, ctx.marta, ctx.network, "tools/list")

    assert length(tools) == 37
    assert %{"status" => "published"} = propose(ctx, "process-test-1", @wool)

    # a second server on the same database: what the first one wrote is still there
    %{port: second} = start_server()
    result = call(second, ctx.marta, ctx.network, "search", %{"question" => "mineral wool"})
    assert JSON.encode!(result.body) =~ @wool
  end

  test "MC6 delivers notices in the background", ctx do
    {:ok, config, _} = Composition.load_config(ctx.network)
    d = Composition.deps(ctx.network, config)
    :ok = d.network_status.record(d.scope, :active)

    call(ctx.port, ctx.marta, ctx.network, "subscribe", %{
      "requestId" => "process-sub-1",
      "target" => %{"area" => "projects"}
    })

    propose(ctx, "process-test-2", "Roofs use EPDM.")
    Application.delete_env(:tejente_knowledge, WebhookNotifier)

    log =
      capture_log([level: :warning], fn ->
        Scheduler.tick(:deliver_notices,
          deps: fn id -> Composition.deps(id, config) end,
          network_status: Tejente.Knowledge.Shared.Infrastructure.EctoNetworkStatus,
          handle: nil
        )
      end)

    assert log =~ "Roofs use EPDM."
  end

  test "MC6 refuses to serve with another embedding model", ctx do
    propose(ctx, "process-test-3", "Walls use brick.")
    assert :ok = Boot.check_embedding_model!()

    previous = Application.get_env(:tejente_web, Composition, [])

    Application.put_env(:tejente_web, Composition, embedder: TejenteWeb.Test.OtherEmbedder)

    on_exit(fn -> Application.put_env(:tejente_web, Composition, previous) end)

    error = assert_raise RuntimeError, fn -> Boot.check_embedding_model!() end
    assert error.message =~ "hashing-64"
    assert error.message =~ "test/other"
  end

  test "MC6 refuses an unknown actor", ctx do
    stranger = member(create_network(unique("q"), @areas), "eve")
    assert %{status: 403} = rpc(ctx.port, stranger, ctx.network, "tools/list")
  end

  test "MC6 leaves the database usable", _ctx do
    dimensions = Application.fetch_env!(:tejente_knowledge, :embedding_dimensions)

    %{rows: [[type]]} =
      Repo.query!("""
      SELECT format_type(atttypid, atttypmod) FROM pg_attribute
      WHERE attrelid = 'knowledge.vector_index'::regclass AND attname = 'embedding'
      """)

    assert type == "vector(#{dimensions})"
  end
end
