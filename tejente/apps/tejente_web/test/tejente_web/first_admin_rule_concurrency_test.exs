defmodule TejenteWeb.FirstAdminRuleConcurrencyTest do
  # AUTH22: the first administrator of a network is one, whatever overlaps. Real connections: the first
  # side runs inside an open transaction, so it holds its locks until the end of the block.
  use ExUnit.Case, async: false

  alias Tejente.Networks.Memberships.Application.{
    AcceptInvitation,
    CreateInvitation,
    WithdrawFirstInvitation
  }

  alias Tejente.Networks.Memberships.Infrastructure.Persistence.EctoMembershipRepository,
    as: Members

  alias Tejente.Networks.Memberships.Infrastructure.Persistence.EctoInvitationRepository,
    as: Invitations

  alias Tejente.Networks.Shared.Infrastructure.Repo
  alias Tejente.Shared.Actor
  alias TejenteWeb.Test.{AuthHelpers, McpHelpers}

  setup_all do: McpHelpers.real_connections()

  setup do
    network = McpHelpers.create_network(McpHelpers.unique("fad"), [])
    McpHelpers.seed_roles(network, ["role:admin"])
    %{network: network, instance: AuthHelpers.create_user(["instance_admin"]).actor}
  end

  defp invite(ctx, name) do
    CreateInvitation.run(%{
      actor: ctx.instance,
      network: ctx.network,
      email: "#{name}@example.com",
      actor_id: name,
      kind: :person,
      roles: ["role:admin"],
      admin: true
    })
  end

  defp admins(ctx), do: Enum.count(Members.list(ctx.network), & &1.admin)

  defp pending(ctx), do: Enum.count(Invitations.list(ctx.network), &(&1.status == :pending))

  # holds `first` uncommitted while `second` starts; answers both and whether the second had to wait
  defp overlap(first, second) do
    {:ok, {done, task, waited?}} =
      Repo.transaction(fn ->
        done = first.()
        task = Task.async(second)
        early = Task.yield(task, 500)
        {done, early || task, early == nil}
      end)

    second_done =
      case task do
        {:ok, result} -> result
        task -> Task.await(task)
      end

    {done, second_done, waited?}
  end

  test "AUTH22 of two first-administrator invitations at once, the second waits and is refused",
       ctx do
    assert {{:ok, _}, {:error, :first_admin_not_needed}, true} =
             overlap(fn -> invite(ctx, "ana") end, fn -> invite(ctx, "eva") end)

    assert pending(ctx) == 1
  end

  test "AUTH22 many at once leave one", ctx do
    results =
      ~w(ana eva leo mia noa)
      |> Enum.map(&Task.async(fn -> invite(ctx, &1) end))
      |> Task.await_many(30_000)

    assert Enum.count(results, &match?({:ok, _}, &1)) == 1
    assert Enum.count(results, &match?({:error, :first_admin_not_needed}, &1)) == 4
    assert pending(ctx) == 1
  end

  test "AUTH22 an invitation made while the first is being accepted never makes a second administrator",
       ctx do
    {:ok, %{token: token}} = invite(ctx, "ana")
    user = AuthHelpers.create_user()

    accept = fn -> AcceptInvitation.run(%{user_id: user.id, token: token}) end

    assert {{:ok, _}, {:error, :first_admin_not_needed}, _} =
             overlap(accept, fn -> invite(ctx, "eva") end)

    assert {:error, :first_admin_not_needed} = invite(ctx, "leo")
    assert admins(ctx) == 1
    assert pending(ctx) == 0
  end

  test "AUTH22 a withdrawal waits for the acceptance under way, and then is refused", ctx do
    {:ok, %{invitation: invitation, token: token}} = invite(ctx, "ana")
    user = AuthHelpers.create_user()

    accept = fn -> AcceptInvitation.run(%{user_id: user.id, token: token}) end

    withdraw = fn ->
      WithdrawFirstInvitation.run(%{
        actor: ctx.instance,
        network: ctx.network,
        id: invitation.id
      })
    end

    assert {{:ok, _}, {:error, :not_withdrawable}, true} = overlap(accept, withdraw)
    assert admins(ctx) == 1
  end
end
