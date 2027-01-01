defmodule TejenteWeb.ImportNoticesLiveTest do
  # NI23 (SPRINT-182): while the search of an imported network is still being built, its screens say so.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Knowledge.Shared.Infrastructure.Repo
  alias TejenteWeb.Test.McpHelpers

  setup %{conn: conn} do
    network = McpHelpers.create_network(McpHelpers.unique("red"))
    {conn, user} = log_in(conn)
    McpHelpers.add_member(network, user, "ana", [], true)
    %{conn: put_req_header(conn, "accept-language", "en"), network: network}
  end

  defp indexing(network, value) do
    Repo.query!(
      "INSERT INTO knowledge.network_status (network_id, status, indexing, updated_at) VALUES ($1, 'active', $2, now()) " <>
        "ON CONFLICT (network_id) DO UPDATE SET indexing = $2",
      [network, value]
    )
  end

  test "NI23 the screens say that the search is being built, or that it could not be", %{
    conn: conn,
    network: network
  } do
    {:ok, view, _} = live(conn, "/n/#{network}/today")
    refute has_element?(view, "#network-indexing")

    for value <- ~w(words meaning) do
      indexing(network, value)
      {:ok, view, _} = live(conn, "/n/#{network}/today")
      assert has_element?(view, "#network-indexing[role=status]", "still being built")
    end

    indexing(network, "failed")
    {:ok, view, _} = live(conn, "/n/#{network}/today")
    assert has_element?(view, "#network-indexing", "could not be built")
  end

  test "NX16 who follows the link to the export signed out comes back to it after signing in", %{
    network: network
  } do
    user = create_user()
    McpHelpers.add_member(network, user, "bea", [], true)
    path = "/n/#{network}/settings/export"

    conn = get(build_conn(), path)
    assert redirected_to(conn) == "/log-in"

    conn =
      post(conn, "/log-in", %{"user" => %{"email" => user.email, "password" => user.password}})

    assert redirected_to(conn) == path
  end
end
