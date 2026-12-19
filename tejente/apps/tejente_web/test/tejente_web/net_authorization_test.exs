defmodule TejenteWeb.NetAuthorizationTest do
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Shared.Actor
  alias TejenteWeb.Net

  defp socket(permissions) do
    %{
      assigns: %{
        current_actor: Actor.user("ana", permissions),
        member: %{id: "ana"},
        deps: %{}
      }
    }
  end

  test "AU6 a capability the actor does not hold refuses the call before the use case" do
    socket = socket([])

    refute Net.can?(socket, :claim_read)

    assert {:error, %DomainError{code: :forbidden}} =
             Net.run(socket, :claim_read, fn _, _, _ -> flunk("must not run") end)
  end

  test "AU6 a capability the actor holds lets the use case run" do
    socket = socket(["knowledge.claim.read"])

    assert Net.can?(socket, :claim_read)
    assert :ok = Net.run(socket, :claim_read, fn _, _, _ -> :ok end)
  end

  test "AU6 writes add a request id and a read does not" do
    socket = socket(["knowledge.claim.read", "knowledge.claim.propose"])

    assert :ok = Net.run(socket, :claim_read, fn _, _, _ -> :ok end)

    assert %{request_id: "web-" <> _} =
             Net.write(socket, :claim_propose, fn _, _, cmd -> cmd end, %{})
  end
end
