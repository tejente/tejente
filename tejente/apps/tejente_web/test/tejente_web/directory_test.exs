defmodule TejenteWeb.DirectoryTest do
  # WB4: what a screen reads of the directory. MB6: only the members of the network read it.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Shared.Actor
  alias TejenteWeb.Directory
  alias TejenteWeb.Test.McpHelpers

  test "MB6 the names of the members come by actor id, and there are none for whoever cannot read them",
       %{conn: conn} do
    net = McpHelpers.create_network("estudio")
    {_conn, user} = log_in(conn)
    McpHelpers.add_member(net, user, "ana", [])

    {:ok, members} = Directory.members(Actor.system(), net)
    expected = for m <- members, into: %{}, do: {m.actor_id, m.name}

    assert Map.has_key?(expected, "ana")
    assert Directory.names(Actor.system(), net) == expected
    assert Directory.names(nil, net) == %{}
    assert Directory.names(Actor.system(), "no-such-network") == %{}
  end
end
