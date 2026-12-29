defmodule TejenteWeb.TodayLiveTest do
  # PN22: «Today», the sum of the trays of the agents of a person, read only.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Accounts.ApiKeys.Application.CreateApiKey
  alias Tejente.Knowledge.ExternalSystems.Domain.{Endpoint, ExternalSystem}
  alias Tejente.Knowledge.Handoffs.Application.{Acknowledge, Send}
  alias Tejente.Knowledge.Workflows.Application.Propose, as: ProposeWorkflow
  alias TejenteWeb.ApiKeyProfiles
  alias TejenteWeb.Test.WebHelpers

  setup %{conn: conn} do
    WebHelpers.network_with_members(conn, "hoy", ["role:partner"])
  end

  defp agent_key(user, name, permissions \\ ApiKeyProfiles.for_scopes(["write", "decide"])) do
    id = Ecto.UUID.generate()

    {:ok, _} =
      CreateApiKey.run(%{
        id: id,
        name: name,
        permissions: permissions,
        network: "hoy",
        actor: user.actor,
        available_for_handoffs: true
      })

    %{id: id, name: name}
  end

  defp send!(text, agent \\ nil) do
    {:ok, sent} =
      Send.run(
        WebHelpers.deps("hoy"),
        "marta",
        %{
          request_id: "today-" <> text,
          to: "ana",
          area: "projects",
          text: text,
          agent: agent
        },
        %{key: "muse", key_id: "k-muse"}
      )

    sent.handoff_id
  end

  defp main(view), do: view |> element("main.cj-main") |> render()

  test "PN22 two agents: the sum, grouped and ordered, with the agent of each item and no button",
       %{conn: conn, user: ana} do
    claude = agent_key(ana, "claude-code")
    agent_key(ana, "muse-agent")
    for_claude = send!("Only for claude.", claude)
    for_any = send!("For any of them.")

    proposal =
      WebHelpers.propose("hoy", "marta", "rules", "Meetings end on time.").claim_id

    {:ok, view, _} = live(conn, "/n/hoy/today")

    assert has_element?(view, "h1", "Hoy")
    assert has_element?(view, "#today-total", "3")
    assert has_element?(view, "#today-handoff h2", "2")
    assert has_element?(view, "#today-decision h2", "1")

    html = main(view)
    [_, claude_row] = String.split(html, "today-handoff-#{for_claude}", parts: 2)
    refute claude_row |> String.split("</li>") |> hd() =~ "muse-agent"
    [_, any_row] = String.split(html, "today-handoff-#{for_any}", parts: 2)
    any_row = any_row |> String.split("</li>") |> hd()
    assert any_row =~ "claude-code"
    assert any_row =~ "muse-agent"

    # decisions and handoffs block: oldest first, so the handoffs come before the proposal
    assert :binary.match(html, "today-handoff") < :binary.match(html, "today-decision")
    assert html =~ "handoff ack"
    assert has_element?(view, ~s(a[href="/n/hoy/decide?tipo=propuestas"]))
    assert html =~ proposal
    refute html =~ ~r/<(button|form|input|select|textarea)\b/
    refute html =~ "phx-click"
  end

  test "PN22 it follows what is closed, and shows nothing the person does not decide", %{
    conn: conn,
    user: ana
  } do
    claude = agent_key(ana, "claude-code")
    handoff = send!("Look at it.")
    {:ok, view, _} = live(conn, "/n/hoy/today")
    assert has_element?(view, "#today-handoff")

    {:ok, _} =
      Acknowledge.run(
        WebHelpers.deps("hoy"),
        "ana",
        %{request_id: "today-ack", handoff_id: handoff},
        %{key: claude.name, key_id: claude.id}
      )

    send(view.pid, {:network_changed, "hoy"})
    refute has_element?(view, "#today-handoff")
    assert main(view) =~ "Nada pendiente"

    # marta decides in `rules`; a member with no role does not
    {outsider, user} = TejenteWeb.Test.AuthHelpers.log_in(build_conn())
    TejenteWeb.Test.McpHelpers.add_member("hoy", user, "eva", [])
    agent_key(user, "eva-agent")
    WebHelpers.propose("hoy", "marta", "rules", "Zurbaran terms close monthly.")

    {:ok, view, _} = live(outsider, "/n/hoy/today")
    refute main(view) =~ "Zurbaran"
  end

  test "XN3 a waiting workflow says which external systems get case data", %{conn: _conn} do
    register_system("extsys_today", "Acme ERP")
    marta = Process.get({WebHelpers, :users, "hoy"})["marta"]
    agent_key(marta, "marta-agent")

    {:ok, _} =
      ProposeWorkflow.run(WebHelpers.deps("hoy"), "marta", %{
        request_id: "today-workflow",
        area: "projects",
        name: "Delivery",
        phases: [
          %{
            name: "Draft",
            responsible: %{person: "marta"},
            closes: "A draft",
            work_title: "Draft {case}"
          }
        ],
        notifies: [%{system: "extsys_today", events: [%{event: "case.started"}]}]
      })

    {:ok, view, _} = live(WebHelpers.owner_conn("hoy", "marta"), "/n/hoy/today")

    assert view |> element("#today-workflow [data-systems]") |> render() =~
             "Los datos del caso salen de la red"

    assert main(view) =~ "Acme ERP (case.started)"
    refute main(view) =~ "never-shown"
  end

  defp register_system(id, name) do
    system = %ExternalSystem{
      id: id,
      name: name,
      created_by: "marta",
      created_at: DateTime.utc_now(),
      confirmed: %Endpoint{
        url: "https://hidden.example.com/?key=never-shown",
        secret: "whsec_" <> Base.encode64("secret"),
        areas: :all
      }
    }

    deps = WebHelpers.deps("hoy")
    deps.uow.in_areas(deps.scope, [], &deps.external_systems.insert(&1, system))
  end

  test "PN22 without an agent it says so and leads to Connect; Decide leads to Today", %{
    conn: conn
  } do
    {:ok, view, _} = live(conn, "/n/hoy/today")
    assert has_element?(view, ~s(a[href="/n/hoy/connect"]), "Conectar un agente")

    {:ok, decide, _} = live(conn, "/n/hoy/decide")
    assert has_element?(decide, ~s(a#to-today[href="/n/hoy/today"]))
  end
end
