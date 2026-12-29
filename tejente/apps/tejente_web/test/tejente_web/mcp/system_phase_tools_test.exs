defmodule TejenteWeb.Mcp.SystemPhaseToolsTest do
  # XP (SPRINT-150, ADR-143): the phase of an external system in the workflow and work tools.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Knowledge.ExternalSystems.Domain.{Endpoint, ExternalSystem}
  alias Tejente.Knowledge.Infrastructure.Stores
  alias TejenteWeb.Test.McpHelpers, as: H

  setup do
    %{port: port} = H.start_server()
    network = H.create_network(H.unique("red"))
    register(network, "extsys_a", "n8n")
    owner = H.areas() |> hd() |> Map.fetch!("owner")

    token =
      H.member(
        network,
        "boss",
        :person,
        Enum.filter([owner], &String.starts_with?(&1, "role:")),
        nil,
        true
      )

    call = fn tool, args ->
      %{error?: false, body: body} = H.call(port, token, network, tool, args)
      body
    end

    %{call: call, area: H.areas() |> hd() |> Map.fetch!("id")}
  end

  defp register(network, id, name) do
    system = %ExternalSystem{
      id: id,
      name: name,
      created_by: "boss",
      created_at: DateTime.utc_now(),
      confirmed: %Endpoint{
        url: "https://hidden.example.com/hook",
        secret: "whsec_" <> Base.encode64("secret"),
        areas: :all
      }
    }

    store = Stores.postgres().external_systems
    scope = TejenteWeb.Composition.scheduled_deps(network).scope
    Stores.postgres().uow.in_areas(scope, [], &store.insert(&1, system))
  end

  test "XP1 XP2 a phase is given to a system, and get, work and case name it", %{
    call: call,
    area: area
  } do
    phase = %{
      "name" => "Build",
      "responsible" => %{"system" => "extsys_a"},
      "closes" => "Built",
      "workTitle" => "Build {case}"
    }

    created =
      call.("workflow", %{
        "action" => "create",
        "requestId" => Ecto.UUID.generate(),
        "area" => area,
        "name" => "Delivery",
        "phases" => [phase]
      })

    call.("decide", %{
      "requestId" => Ecto.UUID.generate(),
      "ids" => [created["versionId"]],
      "action" => "approve"
    })

    got = call.("workflow", %{"action" => "get", "id" => created["workflowId"]})
    assert [%{"responsible" => responsible}] = got["phases"]
    assert responsible == %{"system" => "extsys_a", "name" => "n8n"}
    refute inspect(got) =~ "hidden.example"

    # what get answers is taken back
    call.("workflow", %{
      "action" => "update",
      "requestId" => Ecto.UUID.generate(),
      "id" => created["workflowId"],
      "phases" => got["phases"]
    })

    started =
      call.("workflow", %{
        "action" => "case-start",
        "requestId" => Ecto.UUID.generate(),
        "area" => area,
        "name" => "Acme"
      })

    work = call.("work", %{"action" => "get", "id" => started["workId"]})
    system = %{"id" => "extsys_a", "name" => "n8n"}
    assert work["system"] == system
    assert work["assignees"] == []

    found = call.("workflow", %{"action" => "case-get", "id" => started["caseId"]})
    assert found["waitsFor"] == %{"system" => system}
  end

  test "XP12 case-resend is a workflow action, explained, that says nothing of the code", %{
    call: call,
    area: area
  } do
    phase = %{
      "name" => "Build",
      "responsible" => %{"system" => "extsys_a"},
      "closes" => "Built",
      "workTitle" => "Build {case}"
    }

    created =
      call.("workflow", %{
        "action" => "create",
        "requestId" => Ecto.UUID.generate(),
        "area" => area,
        "name" => "Delivery",
        "phases" => [phase]
      })

    call.("decide", %{
      "requestId" => Ecto.UUID.generate(),
      "ids" => [created["versionId"]],
      "action" => "approve"
    })

    started =
      call.("workflow", %{
        "action" => "case-start",
        "requestId" => Ecto.UUID.generate(),
        "area" => area,
        "name" => "Acme"
      })

    sent =
      call.("workflow", %{
        "action" => "case-resend",
        "requestId" => Ecto.UUID.generate(),
        "id" => started["caseId"]
      })

    assert sent == %{
             "caseId" => started["caseId"],
             "workId" => started["workId"],
             "phase" => "Build"
           }

    assert JSON.encode!(call.("help", %{"tool" => "workflow"})) =~ "case-resend"
  end
end
