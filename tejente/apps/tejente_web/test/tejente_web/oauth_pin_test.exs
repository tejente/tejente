defmodule TejenteWeb.OAuthPinTest do
  @moduledoc "OA2, OA3 (request 12): the PIN door with the real members of a network."
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  alias Tejente.Accounts.OAuth.{RequestPin, VerifyPin}
  alias Tejente.Networks.Memberships.Application.AddMember
  alias Tejente.Shared.Actor
  alias TejenteWeb.Test.AuthHelpers

  setup_all do: real_connections()

  setup do
    network = create_network(unique("pin"))
    other = create_network(unique("pin-other"))
    user = AuthHelpers.create_user()

    :ok =
      AddMember.run(%{
        actor: Actor.system(),
        network: network,
        user_id: user.id,
        actor_id: "laura",
        kind: :person,
        roles: [],
        admin: false
      })

    stranger = AuthHelpers.create_user()
    {:ok, network: network, other: other, user: user, stranger: stranger}
  end

  defp ask(email, network, ip \\ "203.0.113.7") do
    RequestPin.run(%{
      email: email,
      network: network,
      client_name: "Muse",
      scopes: ["read", "net:#{network}"],
      ip: ip
    })
  end

  test "OA3 a member of the network gets a PIN and it opens exactly their authorization", ctx do
    assert {:ok, %{request_id: id, delivery: %{pin: pin, network: network}}} =
             ask(ctx.user.email, ctx.network)

    assert network == ctx.network

    assert {:ok, %{email: email, network: ^network, scopes: scopes}} =
             VerifyPin.run(%{request_id: id, pin: pin})

    assert email == ctx.user.email
    assert "net:#{network}" in scopes
  end

  test "OA3 someone registered but not in the network, and a stranger, get no PIN and the same answer",
       ctx do
    assert {:ok, %{request_id: a, delivery: nil}} = ask(ctx.stranger.email, ctx.network)
    assert {:ok, %{request_id: b, delivery: nil}} = ask(ctx.user.email, ctx.other)

    assert {:ok, %{request_id: c, delivery: nil}} =
             ask("nobody-#{ctx.network}@example.com", ctx.network)

    assert Enum.all?([a, b, c], &match?({:ok, _}, Ecto.UUID.cast(&1)))
    assert {:error, :invalid_pin} = VerifyPin.run(%{request_id: a, pin: "123456"})
  end
end
