defmodule TejenteWeb.Mcp.WorkflowNotifiesToolsTest do
  # XN1-XN3 (SPRINT-149, ADR-142): `notifies` and `systems` of the workflow tool.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Knowledge.ExternalSystems.Domain.{Endpoint, ExternalSystem}
  alias Tejente.Knowledge.Infrastructure.Stores
  alias TejenteWeb.Test.McpHelpers, as: H

  @url "https://hidden.example.com/hook?key=never-shown"

  setup do
    %{port: port} = H.start_server()
    %{port: port, network: H.create_network(H.unique("red"))}
  end

  test "XN3 systems lists id and name, create takes notifies and get names them", ctx do
    register(ctx.network, "extsys_a", "n8n")
    token = H.member(ctx.network, "boss", :person, [], nil, true)

    call = fn args ->
      %{error?: false, body: body} = H.call(ctx.port, token, ctx.network, "workflow", args)
      body
    end

    area = H.areas() |> hd() |> Map.fetch!("id")

    assert %{"systems" => [%{"id" => "extsys_a", "name" => "n8n"}]} =
             listed = call.(%{"action" => "systems", "area" => area})

    refute inspect(listed) =~ "hidden.example"

    created =
      call.(%{
        "action" => "create",
        "requestId" => Ecto.UUID.generate(),
        "area" => area,
        "name" => "Delivery",
        "phases" => [
          %{
            "name" => "Draft",
            "responsible" => %{"person" => "boss"},
            "closes" => "A draft",
            "workTitle" => "Draft {case}"
          }
        ],
        "notifies" => [
          %{
            "system" => "extsys_a",
            "events" => [%{"event" => "case.started", "phases" => ["draft"]}]
          }
        ]
      })

    got = call.(%{"action" => "get", "id" => created["workflowId"]})

    assert got["pending"]["notifies"] == [
             %{
               "system" => "extsys_a",
               "name" => "n8n",
               "events" => [%{"event" => "case.started", "phases" => ["Draft"]}]
             }
           ]

    refute inspect(got) =~ "hidden.example"
  end

  defp register(network, id, name) do
    now = DateTime.utc_now()

    system = %ExternalSystem{
      id: id,
      name: name,
      created_by: "boss",
      created_at: now,
      confirmed: %Endpoint{url: @url, secret: "whsec_" <> Base.encode64("secret"), areas: :all}
    }

    store = Stores.postgres().external_systems
    uow = Stores.postgres().uow
    scope = TejenteWeb.Composition.scheduled_deps(network).scope
    uow.in_areas(scope, [], &store.insert(&1, system))
  end
end
