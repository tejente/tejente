defmodule TejenteWeb.WorkWaitingRefreshTest do
  # WK45 end to end: the database notifies what the use case commits, and the screen reads again by itself.
  # Real connections: a sandboxed transaction never commits, so it notifies nobody.
  use ExUnit.Case, async: false

  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import TejenteWeb.Test.AuthHelpers

  alias Tejente.Knowledge.Shared.Infrastructure.EventNotifier
  alias Tejente.Knowledge.Work.Application.{Close, Create}
  alias TejenteWeb.PubSubRelay
  alias TejenteWeb.Test.{McpHelpers, WebHelpers}

  @endpoint TejenteWeb.Endpoint

  setup_all do: McpHelpers.real_connections()

  setup do
    network = "refresh-#{System.unique_integer([:positive])}"
    McpHelpers.create_network(network, [%{"id" => "projects", "owner" => "role:partner"}])
    {conn, ana} = log_in(build_conn())
    McpHelpers.add_member(network, ana, "ana", ["role:partner"])
    start_supervised!(EventNotifier)
    %{conn: conn, network: network}
  end

  defp create!(network, title, fields \\ %{}) do
    cmd = %{request_id: "r-#{System.unique_integer([:positive])}", area: "projects", title: title}
    {:ok, %{work_id: id}} = Create.run(WebHelpers.deps(network), "ana", Map.merge(cmd, fields))
    id
  end

  # the notification travels through Postgres: wait for the screen, two seconds at most
  defp eventually(check, tries \\ 100) do
    cond do
      check.() -> true
      tries == 0 -> false
      true -> Process.sleep(20) && eventually(check, tries - 1)
    end
  end

  test "WK45 closing the last dependency takes the mark off with nobody sending the message", %{
    conn: conn,
    network: network
  } do
    legal = create!(network, "Textos legales")
    id = create!(network, "Publicar", %{depends_on: [legal]})
    mark = ~s([data-work="#{id}"] [data-work-waiting])

    {:ok, view, _} = live(conn, "/n/#{network}/work")
    assert has_element?(view, mark)
    :ok = PubSubRelay.subscribe(network)

    {:ok, _} =
      Close.run(WebHelpers.deps(network), "ana", %{
        request_id: "r-#{System.unique_integer([:positive])}",
        id: legal,
        outcome: :done,
        reason: "Hecho"
      })

    assert_receive {:network_changed, ^network}, 2_000
    assert eventually(fn -> not has_element?(view, mark) end)
  end
end
