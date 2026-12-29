defmodule TejenteWeb.NoticeEdgeTest do
  # XN6, XN7 (SPRINT-149, ADR-142): the names and the address a notice carries.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Knowledge.Shared.Domain.Scope
  alias TejenteWeb.{Composition, NoticeEdge}
  alias TejenteWeb.Test.McpHelpers

  test "XN6 gives the sender the names of the members, never an address, and the case page", %{
    conn: conn
  } do
    network = McpHelpers.create_network(McpHelpers.unique("red"))
    {_conn, user} = log_in(conn)
    McpHelpers.add_member(network, user, "ana", [], true)
    scope = Scope.new(network)

    assert Composition.scheduled_deps(network).notice_edge == NoticeEdge
    assert %{id: ^network, name: name} = NoticeEdge.network(scope)
    assert is_binary(name)
    names = NoticeEdge.names(scope)
    assert Map.has_key?(names, "ana")
    refute inspect(names) =~ "@"
    assert NoticeEdge.case_link(scope, "case_1") =~ "/n/#{network}/cases/case_1"
  end
end
